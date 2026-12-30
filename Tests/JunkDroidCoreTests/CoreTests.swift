import XCTest
@testable import JunkDroidCore

/// Everything here happens in a temporary folder that stands in for the home folder, with a fake Trash.
final class CoreTests: XCTestCase {
    private var root: URL!
    private var home: URL { root.appendingPathComponent("home") }
    private var applications: URL { root.appendingPathComponent("Applications") }
    private var trash: URL { root.appendingPathComponent("trash") }
    private var locations: Locations { Locations(home: home, applicationFolders: [applications]) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("JunkDroidTests-\(UUID().uuidString)")
        for folder in [home, applications, trash] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    // MARK: Helpers

    @discardableResult
    private func file(_ path: String, bytes: Int = 10, daysOld: Double = 90, contents: String? = nil) throws -> URL {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (contents.map { Data($0.utf8) } ?? Data(repeating: 1, count: bytes)).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -daysOld * 86400)], ofItemAtPath: url.path)
        return url
    }

    @discardableResult
    private func app(_ name: String, _ id: String, program: String = "x") throws -> URL {
        let url = applications.appendingPathComponent("\(name).app")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        let info: NSDictionary = ["CFBundleIdentifier": id, "CFBundleExecutable": "main"]
        try info.write(to: url.appendingPathComponent("Contents/Info.plist"))
        try Data(program.utf8).write(to: url.appendingPathComponent("Contents/MacOS/main"))
        return url
    }

    private var policy: SafetyPolicy { SafetyPolicy(locations: locations, keep: SafetyPolicy.defaultKeep(home: home)) }

    private func scanner(protected: Bool = false) -> JunkScanner {
        JunkScanner(locations: locations, matcher: OwnerMatcher(apps: InstalledApp.all(in: [applications])), policy: policy,
                includeProtected: protected)
    }

    private func cleaner(running: [String] = []) -> Cleaner {
        let trash = trash
        return Cleaner(policy: policy, running: { running }, openFiles: { .none }) { url in
            let target = trash.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }
    }

    private func path(_ relative: String) -> URL { home.appendingPathComponent(relative) }

    // MARK: Leftovers

    func testFindsFilesOfAMissingAppAndGroupsThem() async throws {
        try file("Library/Application Support/boringNotch/state")
        try file("Library/Preferences/theboringteam.boringnotch.plist")
        try file("Library/HTTPStorages/theboringteam.boringnotch/db")
        try file("Library/Preferences/fyi.lunar.Lunar.plist")
        let found = await scanner().leftovers()
        XCTAssertEqual(Set(found.map(\.name)), ["Boring Notch", "Lunar"])
        XCTAssertEqual(found.first { $0.name == "Boring Notch" }?.files.count, 3)
        XCTAssertEqual(found.first { $0.name == "Lunar" }?.confidence, .likely, "Only preferences")
        XCTAssertEqual(found.first { $0.name == "Boring Notch" }?.confidence, .unsure, "It has a data folder")
    }

    func testInstalledAppsAreNotLeftovers() async throws {
        try app("Brave Browser", "com.brave.Browser")
        try app("GlassLink", "io.github.someone.glasslink")
        try app("Docker", "com.docker.docker")
        try file("Library/Preferences/com.brave.Browser.origin.plist")
        try file("Library/Application Support/BraveSoftware/Brave-Browser/x")
        try file("Library/Preferences/dev.local.GlassLink.plist")
        try file("Library/Application Support/docker-secrets-engine/x")
        try file("Library/Preferences/com.electron.dockerdesktop.plist")
        let found = await scanner().leftovers()
        XCTAssertEqual(found.map(\.name), [])
    }

    func testSystemFilesAreNeverListed() async throws {
        try file("Library/Preferences/com.apple.dock.plist")
        try file("Library/Application Support/AddressBook/x")
        try file("Library/Preferences/group.com.apple.mail.plist")
        try file("Library/Caches/com.apple.Safari/x", bytes: 3 << 20)
        let found = await scanner().leftovers()
        let caches = await scanner().caches()
        XCTAssertTrue(found.isEmpty)
        XCTAssertTrue(caches.isEmpty)
    }

    func testGlobalPreferencesAreNeverTouched() async throws {
        for name in [".GlobalPreferences.plist", ".GlobalPreferences_m.plist", "ByHost/.GlobalPreferences.\(UUID().uuidString).plist"] {
            let url = try file("Library/Preferences/\(name)")
            XCTAssertNotNil(policy.refusal(for: url), name)
        }
        try file("Library/Preferences/group.tvappservices.container.plist")
        let found = await scanner().leftovers()
        XCTAssertEqual(found.map(\.name), [])
    }

    func testOddlyNamedFilesOfInstalledApps() async throws {
        try app("PyCharm", "com.jetbrains.pycharm")
        try app("macToys", "io.github.someone.mactoys", program: "uses org.example.oldtool here")
        try file("Library/Preferences/jetbrains.py.263.plist")
        try file("Library/Preferences/io.github.someone.glassclip.demo.plist")
        try file("Library/Preferences/org.example.oldtool.plist")
        let found = await scanner().leftovers()
        XCTAssertEqual(found.map(\.name), [])
    }

    func testEmptyFoldersAloneAreNotListed() async throws {
        try FileManager.default.createDirectory(at: path("Library/Application Scripts/org.p0deje.Maccy"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: path("Library/Application Scripts/fyi.lunar.Lunar"), withIntermediateDirectories: true)
        try file("Library/Preferences/fyi.lunar.Lunar.plist")
        let found = await scanner().leftovers()
        XCTAssertEqual(found.map(\.name), ["Lunar"])
        XCTAssertEqual(found.first?.files.count, 2, "Empty folders still go along with the app's other files")
    }

    func testStableChromeIsALeftoverNextToChromeBeta() async throws {
        try app("Google Chrome Beta", "com.google.Chrome.beta")
        try file("Library/Application Support/Google/Chrome/Default/x")
        try file("Library/Application Support/Google/Chrome Beta/Default/x")
        let found = await scanner().leftovers()
        XCTAssertEqual(found.flatMap(\.files).map(\.url.lastPathComponent), ["Chrome"])
    }

    func testBrowserConnectorsBelongToTheAppThatMadeThem() async throws {
        let program = try file(".claude/chrome/host")
        try file("Library/Application Support/Vivaldi/NativeMessagingHosts/a.json", contents: #"{"path": "\#(program.path)"}"#)
        try file("Library/Application Support/Arc/User Data/NativeMessagingHosts/a.json", contents: #"{"path": "/nowhere/host"}"#)
        let found = await scanner().leftovers()
        XCTAssertEqual(found.map(\.name), ["Arc"], "Vivaldi's connector still works; Arc's points at nothing")
    }

    func testFolderAnInstalledAppStillMentionsIsLeftAlone() async throws {
        try app("macToys", "io.github.someone.mactoys", program: "…/Application Support/GlassNotch/…")
        try file("Library/Application Support/GlassNotch/limits.json")
        let found = await scanner().leftovers()
        XCTAssertTrue(found.isEmpty)
    }

    func testRecentlyChangedFilesAreUnsure() async throws {
        try file("Library/Application Support/Code/x", daysOld: 2)
        let found = await scanner().leftovers()
        XCTAssertEqual(found.first?.confidence, .unsure)
    }

    func testUnknownNamesAreUnsure() async throws {
        try file("Library/Application Support/Whatsitsname/x")
        let found = await scanner().leftovers()
        XCTAssertEqual(found.first?.confidence, .unsure)
    }

    func testUnreadableFoldersAreUnsure() async throws {
        let secret = try file("Library/Application Support/Microsoft Edge/x").deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: secret.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: secret.path) }
        let found = await scanner().leftovers()
        XCTAssertEqual(found.first?.confidence, .unsure)
        XCTAssertEqual(found.first?.hasUnreadable, true)
    }

    func testLoginItemsAreJudgedByTheirProgram() async throws {
        let program = try file("bin/tool")
        func agent(_ label: String, _ arguments: [String]) throws {
            let url = path("Library/LaunchAgents/\(label).plist")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (["Label": label, "ProgramArguments": arguments] as NSDictionary).write(to: url)
        }
        try agent("local.works", [program.path])
        try agent("local.broken", ["/nowhere/tool"])
        try agent("local.opensmissing", ["/usr/bin/open", "-a", "/nowhere/Thing.app"])
        try agent("local.drive", ["/Volumes/NotPluggedIn/tool"])
        let found = await scanner().leftovers()
        XCTAssertEqual(Set(found.map(\.name)), ["broken", "opensmissing"])
    }

    func testProtectedFoldersAreOnlyScannedWhenAskedTo() async throws {
        try file("Library/Containers/ch.protonvpn.mac/x")
        let without = await scanner().leftovers()
        let with = await scanner(protected: true).leftovers()
        XCTAssertTrue(without.isEmpty)
        XCTAssertEqual(with.map(\.name), ["Proton VPN"])
    }

    // MARK: Caches

    func testCachesAreSortedAndClassified() async throws {
        try file("Library/Caches/pip/x", bytes: 2 << 20)
        try file(".cache/uv/x", bytes: 4 << 20)
        try file(".cache/roboflow/x", bytes: 3 << 20)
        try file(".cache/huggingface/x", bytes: 9 << 20)
        try file("Library/Caches/tiny/x")
        let found = await scanner().caches()
        XCTAssertEqual(found.map(\.name), ["uv", "roboflow", "pip"], "Hugging Face is kept, tiny is too small")
        XCTAssertEqual(found.map(\.kind), [.rebuilds, .slow, .rebuilds])
    }

    func testSharedVendorCacheWaitsForEveryApp() async throws {
        try app("Google Chrome Beta", "com.google.Chrome.beta")
        try file("Library/Caches/Google/Chrome Beta/x", bytes: 2 << 20)
        let found = await scanner().caches()
        let item = try XCTUnwrap(found.first)
        XCTAssertTrue(Cleaner.isRunning(item.owners, among: ["com.google.Chrome.beta"]))
        XCTAssertFalse(Cleaner.isRunning(item.owners, among: ["com.brave.Browser"]))
    }

    func testHardLinksCountOnceAndLinksAreNotFollowed() throws {
        let big = try file("data/big", bytes: 1 << 20)
        try FileManager.default.linkItem(at: big, to: path("data/again"))
        try file("elsewhere/huge", bytes: 5 << 20)
        try FileManager.default.createSymbolicLink(at: path("data/link"), withDestinationURL: path("elsewhere"))
        let usage = DiskUsage.measure(path("data"))
        XCTAssertGreaterThanOrEqual(usage.bytes, 1 << 20)
        XCTAssertLessThan(usage.bytes, 2 << 20)
    }

    // MARK: Uninstalling

    func testUninstallFindsOnlyThatAppsFiles() async throws {
        try app("Visual Studio Code - Insiders", "com.microsoft.VSCodeInsiders")
        try app("Microsoft Outlook", "com.microsoft.Outlook")
        try file("Library/Application Support/Code - Insiders/x")
        try file("Library/Application Support/Code/x")
        try file("Library/Caches/com.microsoft.VSCodeInsiders.ShipIt/x")
        try file("Library/Preferences/com.microsoft.Outlook.plist")
        try file("Library/Preferences/com.microsoft.shared.plist")
        let scanner = scanner()
        let insiders = try XCTUnwrap(scanner.matcher.apps.first { $0.bundleID == "com.microsoft.VSCodeInsiders" })
        let files = await scanner.files(of: insiders)
        XCTAssertEqual(Set(files.map(\.file.url.lastPathComponent)), ["Code - Insiders", "com.microsoft.VSCodeInsiders.ShipIt"])
    }

    func testUninstallingDockerKeepsItsImages() async throws {
        try app("Docker", "com.docker.docker")
        try file("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw")
        try file("Library/Group Containers/group.com.docker/settings.json")
        try file("Library/Application Support/Docker Desktop/x")
        let scanner = scanner(protected: true)
        let files = await scanner.files(of: scanner.matcher.apps[0])
        XCTAssertEqual(files.map(\.file.url.lastPathComponent), ["Docker Desktop"])
    }

    // MARK: Safety

    func testPolicyRefusesEverythingOutsideItsFolders() throws {
        try file("Documents/thesis.docx")
        try file("Library/Application Support/Thing/deep/file")
        try file("Library/Keychains/login.keychain-db")
        try file("Library/Preferences/ByHost/x.plist")
        try file("project/.venv/pyvenv.cfg")
        try file(".cache/tool/pyvenv.cfg")
        try file(".android/avd/x")
        try file(".cache/huggingface/hub/x")
        for refused in ["Documents/thesis.docx", "Documents", "Library", "Library/Caches", "Library/Application Support",
                        "Library/Application Support/Thing/deep", "Library/Keychains/login.keychain-db", "Library/Preferences/ByHost",
                        "project/.venv", ".cache/tool", ".android", ".android/avd", ".cache", ".cache/huggingface",
                        "Library/Application Support/Thing/../../Keychains", "Library/Application Support/missing"] {
            XCTAssertNotNil(policy.refusal(for: path(refused)), refused)
        }
        XCTAssertNil(policy.refusal(for: path("Library/Application Support/Thing")))
        XCTAssertNotNil(policy.refusal(for: home))
        XCTAssertNotNil(policy.refusal(for: URL(fileURLWithPath: "/")))
    }

    func testPolicyRefusesLinksAndLinkedParents() throws {
        try file("Documents/work/file")
        try file("Library/Caches/real/x")
        try FileManager.default.createSymbolicLink(at: path("Library/Caches/work"), withDestinationURL: path("Documents"))
        XCTAssertNotNil(policy.refusal(for: path("Library/Caches/work")))
        XCTAssertNotNil(policy.refusal(for: path("Library/Caches/work/work")))
    }

    func testPolicyRefusesAppleAppsAndSharedFolders() throws {
        let apple = try app("GarageBand", "com.apple.garageband10")
        let other = try app("Other", "com.other.app")
        try file("Library/Application Support/Google/Chrome/x")
        XCTAssertNotNil(policy.refusal(for: apple))
        XCTAssertNil(policy.refusal(for: other))
        XCTAssertNotNil(SafetyPolicy(locations: locations, keep: [], ownBundle: other).refusal(for: other))
        XCTAssertNotNil(policy.refusal(for: path("Library/Application Support/Google")))
        XCTAssertNil(policy.refusal(for: path("Library/Application Support/Google/Chrome")))
    }

    // MARK: Cleaning

    func testCleanAndUndo() throws {
        let cache = try file("Library/Caches/pip/x").deletingLastPathComponent()
        let moved = try cleaner().clean(.init(url: cache, bytes: 10)).get()
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertTrue(cleaner().undo([moved]).isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.appendingPathComponent("x").path))
    }

    func testUndoLeavesARecreatedFolderAlone() throws {
        let cache = try file("Library/Caches/pip/x").deletingLastPathComponent()
        let moved = try cleaner().clean(.init(url: cache, bytes: 10)).get()
        try file("Library/Caches/pip/new")
        XCTAssertEqual(cleaner().undo([moved]).count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.appendingPathComponent("new").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.trashed.path))
    }

    func testCleaningChecksAgainAndSkipsOpenApps() throws {
        let cache = try file("Library/Caches/com.brave.Browser/x").deletingLastPathComponent()
        let open = cleaner(running: ["com.brave.Browser.helper"])
        XCTAssertThrowsError(try open.clean(.init(url: cache, bytes: 1, owners: ["com.brave.Browser"])).get())
        let documents = try file("Documents/x").deletingLastPathComponent()
        XCTAssertThrowsError(try cleaner().clean(.init(url: documents, bytes: 1)).get())
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: documents.path))
    }

    // MARK: Important things are never suggested

    /// Folders people would be very sorry to lose, on a Mac where none of the apps can be found.
    func testImportantFoldersAreNotListedAnywhere() async throws {
        let support = ["1Password", "Bitwarden", "KeePassXC", "Dashlane", "Enpass", "Authy Desktop", "Keybase", "Exodus", "Electrum", "Bitcoin",
                       "Ethereum", "Ledger Live", "@trezor", "bitmonero-monero", "Signal", "Telegram Desktop", "WhatsApp", "ViberPC-viber", "Thunderbird",
                       "Mailspring", "obsidian", "Logseq", "Joplin", "Evernote", "Zotero", "Mendeley Desktop", "calibre", "Anki2", "Scrivener",
                       "Notion", "Postgres", "DBeaverData", "com.tinyapp.TablePlus", "Parallels", "VirtualBox", "OrbStack", "LM Studio", "nomic.ai",
                       "Adobe", "Blackmagic Design", "Ableton", "Native Instruments", "Serato", "rekordbox", "obs-studio", "minecraft",
                       "PrismLauncher", "Steam", "MobileSync", "FileZilla", "Cyberduck", "OpenEmu", "Ollama", "Google", "Microsoft", "JetBrains",
                       "BraveSoftware", "AddressBook", "CallHistoryDB", "CloudDocs"]
        let ids = ["com.agilebits.onepassword7", "com.bitwarden.desktop", "org.keepassxc.keepassxc", "org.whispersystems.signal-desktop.signal",
                   "ru.keepcoder.Telegram", "net.whatsapp.WhatsApp", "md.obsidian", "net.ankiweb.dtop.anki", "org.zotero.zotero", "net.kovidgoyal.calibre",
                   "com.literatureandlatte.scrivener3", "com.bloombuilt.dayone-mac.dayone", "com.ledger.live", "io.exodus.exodus", "org.electrum.electrum",
                   "com.postgresapp.Postgres2.postgres", "com.tinyapp.TablePlus", "com.utmapp.UTM", "com.apple.Notes", "com.apple.mail",
                   "com.valvesoftware.steam", "com.adobe.LightroomClassicCC7", "com.ableton.live", "dev.orbstack.OrbStack", "notion.id"]
        for name in support { try file("Library/Application Support/\(name)/data", bytes: 2 << 20) }
        for id in ids {
            try file("Library/Application Support/\(id)/data", bytes: 2 << 20)
            try file("Library/Caches/\(id)/data", bytes: 2 << 20)
            try file("Library/Containers/\(id)/data")
            try file("Library/Preferences/\(id).plist")
        }
        for name in ["lm-studio", "gpt4all", "dvc", "huggingface"] { try file(".cache/\(name)/data", bytes: 2 << 20) }
        let scanner = scanner(protected: true)
        let leftovers = await scanner.leftovers()
        let caches = await scanner.caches()
        XCTAssertEqual(leftovers.map(\.name), [])
        XCTAssertEqual(caches.map(\.name), [])
        for name in ["Signal", "Exodus", "Adobe"] {
            XCTAssertNotNil(policy.refusal(for: path("Library/Application Support/\(name)")), "The last check refuses it too")
        }
    }

    func testCachesHoldingPersonalThingsAreNotListed() async throws {
        try file("Library/Caches/JetBrains/PyCharm2026.3/index/x", bytes: 2 << 20)
        try file("Library/Caches/JetBrains/PyCharm2026.3/LocalHistory/changes.storageData", bytes: 2 << 20)
        try file("Library/Caches/Google/AndroidStudio2026.1/LocalHistory/changes.storageData", bytes: 2 << 20)
        try file("Library/Caches/pypoetry/virtualenvs/project-py3.13/pyvenv.cfg", bytes: 2 << 20)
        try file("Library/Caches/SomeEditor/Report.docx", bytes: 2 << 20)
        try file(".cache/zsh/zsh_history", bytes: 2 << 20)
        try file("Library/Caches/PhoneLink/Clipboard/Screenshot_20261123_044543.jpg", bytes: 2 << 20)
        try file("Library/Caches/pip/http/sample.docx", bytes: 2 << 20)
        try file("Library/Caches/Firefox/Profiles/cache2/x", bytes: 2 << 20)
        try file("Library/Caches/Blocked/seen", bytes: 2 << 20)
        let blocked = try file("Library/Caches/Blocked/secret/x").deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: blocked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: blocked.path) }
        let found = await scanner().caches()
        XCTAssertEqual(Set(found.map(\.name)), ["pip", "Firefox"])
    }

    func testLeftoversHoldingPersonalThingsAreNeverLikely() async throws {
        try file("Library/Application Support/Code/User/History/a/b.py")
        try file("Library/Application Support/Arc/User Data/Default/Login Data")
        try file("Library/Preferences/company.thebrowser.Browser.plist")
        try file("Library/Application Support/boringNotch/Clips/history.json")
        try file("Library/Application Support/WhoKnows/Thesis.pages")
        let found = await scanner().leftovers()
        XCTAssertEqual(Set(found.map(\.name)), ["Visual Studio Code", "Arc", "Boring Notch"], "Unknown and personal isn't listed at all")
        XCTAssertTrue(found.allSatisfy { $0.confidence == .unsure })
        XCTAssertTrue(found.first { $0.name == "Arc" }?.reason.contains("saved passwords") == true)
    }

    func testUninstallMarksPersonalFilesAndKeepsPreciousOnes() async throws {
        try app("Brave Browser", "com.brave.Browser")
        try app("Obsidian", "md.obsidian")
        try file("Library/Application Support/BraveSoftware/Brave-Browser/Default/Login Data")
        try file("Library/Caches/com.brave.Browser/x")
        try file("Library/Application Support/obsidian/vaults")
        let scanner = scanner()
        let brave = await scanner.files(of: scanner.matcher.apps[0])
        XCTAssertEqual(brave.first { $0.file.url.lastPathComponent == "Brave-Browser" }?.file.usage.personal, "saved passwords")
        XCTAssertNil(brave.first { $0.file.url.lastPathComponent == "com.brave.Browser" }?.file.usage.personal)
        let obsidian = await scanner.files(of: scanner.matcher.apps[1])
        XCTAssertTrue(obsidian.isEmpty)
        XCTAssertEqual(scanner.keptFiles(of: scanner.matcher.apps[1]).map(\.lastPathComponent), ["obsidian"])
    }

    func testBlockedBrowserFoldersHoldingOnlyConnectors() async throws {
        let program = try file("bin/host")
        func connector(_ browser: String, to path: String) throws -> URL {
            let url = try file("Library/Application Support/\(browser)/NativeMessagingHosts/com.example.json")
            try Data(#"{"path": "\#(path)"}"#.utf8).write(to: url)
            return url.deletingLastPathComponent().deletingLastPathComponent()
        }
        let working = try connector("Microsoft Edge", to: program.path)
        let used = try connector("Vivaldi", to: program.path)
        try file("Library/Application Support/Vivaldi/Default/History")
        let dead = try connector("Google/Chrome", to: "/nowhere/host")
        let folders = [working, used, dead]
        // Can be passed through but not listed, which is how macOS guards browser folders.
        for folder in folders { try FileManager.default.setAttributes([.posixPermissions: 0o100], ofItemAtPath: folder.path) }
        defer { for folder in folders { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) } }
        let found = await scanner().leftovers()
        XCTAssertEqual(Set(found.flatMap(\.files).map(\.url.lastPathComponent)), ["Vivaldi", "Chrome"], "Edge holds nothing but a working connector")
        XCTAssertTrue(found.allSatisfy { $0.confidence == .unsure })
    }

    func testKnownAppsAreRecognisedByTheirIDInCaches() async throws {
        try file("Library/Caches/theboringteam.boringnotch/x")
        let found = await scanner().leftovers()
        XCTAssertEqual(found.map(\.name), ["Boring Notch"])
        XCTAssertEqual(found.first?.confidence, .likely)
    }

    func testOnlyReplaceableFilesStartTicked() async throws {
        try app("Firefox", "org.mozilla.firefox")
        let profile = try file("Library/Application Support/Firefox/x").deletingLastPathComponent()
        try file("Library/WebKit/org.mozilla.firefox/x")
        try file("Library/Containers/org.mozilla.firefox/x")
        let logs = try file("Library/Logs/Firefox/x").deletingLastPathComponent()
        try file("Library/Caches/Firefox/x")
        try file("Library/Preferences/org.mozilla.firefox.plist")
        for folder in [profile, logs] { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path) }
        defer { for folder in [profile, logs] { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) } }
        let scanner = scanner(protected: true)
        let files = await scanner.files(of: scanner.matcher.apps[0])
        XCTAssertEqual(files.count, 6)
        XCTAssertEqual(Set(files.filter(\.startsTicked).map(\.file.place)), [.caches, .preferences], "Data and unreadable folders wait for the user")
    }

    func testAnotherCopyOfTheAppKeepsItsFiles() async throws {
        try app("Tool", "com.example.tool")
        try app("Tool copy", "com.example.tool")
        try file("Library/Preferences/com.example.tool.plist")
        let scanner = scanner()
        let files = await scanner.files(of: scanner.matcher.apps[0])
        XCTAssertTrue(files.isEmpty)
    }

    func testSharedGroupsAndPluginsHaveOwners() throws {
        let word = InstalledApp(url: applications.appendingPathComponent("Word.app"), bundleID: "com.vendor.word", name: "Word", groups: ["ABCDE12345.Office"])
        let excel = InstalledApp(url: applications.appendingPathComponent("Excel.app"), bundleID: "com.vendor.excel", name: "Excel", groups: ["ABCDE12345.Office"])
        let matcher = OwnerMatcher(apps: [word, excel], otherIDs: ["com.plugins.reverb"])
        guard case .shared = matcher.owner(of: "ABCDE12345.Office", keyedByID: true) else { return XCTFail("Two apps use it") }
        guard case .shared = matcher.owner(of: "com.plugins.presets", keyedByID: true) else { return XCTFail("A plug-in's developer owns it") }
    }

    // MARK: Files in use

    func testAnythingARunningToolUsesIsLeftAlone() async throws {
        let cache = try file("Library/Caches/sometool/lock", bytes: 2 << 20)
        try file("Library/Application Support/Atoll/log")
        let folder = cache.deletingLastPathComponent()
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
        tool.arguments = ["-f", cache.path]
        tool.standardOutput = FileHandle.nullDevice
        try tool.run()
        defer { tool.terminate() }
        for _ in 0..<50 where OpenFiles.now().user(of: folder) == nil { usleep(20_000) }
        XCTAssertEqual(OpenFiles.now().user(of: folder), "tail")
        XCTAssertNil(OpenFiles.now().user(of: path("Library/Caches/some")), "Only whole folder names count")

        let live = Cleaner(policy: policy, running: { [] }, trash: { _ in throw CocoaError(.featureUnsupported) })
        guard case .failure(let failure) = live.clean(.init(url: folder, bytes: 1)) else { return XCTFail("It was in use") }
        XCTAssertEqual(failure.reason, "In use by tail")
        var scanner = scanner()
        scanner.openFiles = .now()
        let caches = await scanner.caches()
        XCTAssertEqual(caches.first?.usedBy, "tail")
    }

    func testProgramsAreNamedAfterWhatToClose() {
        let claude = "/Users/a/.local/share/claude/versions/bundles/2.1/claude.app/Contents/MacOS/claude"
        let python = "/Users/a/.local/share/uv/python/bin/python3.14", uv = "/Users/a/.local/bin/uv"
        let ghostty = "/Applications/Ghostty.app/Contents/MacOS/ghostty"
        let table: [pid_t: (pid_t, String)] = [
            10: (1, ghostty), 11: (10, "/usr/bin/login"), 12: (11, "/bin/zsh"),
            // Two sessions in a terminal, and one that runs under a background Claude Code.
            20: (12, claude), 21: (20, uv), 22: (21, python),
            30: (12, claude), 31: (30, uv), 32: (31, python),
            40: (1, claude), 41: (40, claude), 42: (41, uv), 43: (42, python),
            // Typed by hand, and run by Claude Code through a shell.
            50: (12, python), 51: (20, "/bin/zsh"), 52: (51, python),
            // Started by macOS itself.
            60: (1, python),
            70: (1, "/Applications/Google Chrome Beta.app/Contents/MacOS/Google Chrome Beta"),
            71: (70, "/Applications/Google Chrome Beta.app/Contents/Frameworks/X.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"),
            90: (51, "/Applications/Xcode.app/Contents/Developer/Toolchains/X.xctoolchain/usr/bin/swift-build"),
            91: (1, "/Applications/Xcode.app/Contents/MacOS/Xcode"),
            // Each other's parent, which can't happen but mustn't hang.
            80: (81, python), 81: (80, uv),
        ]
        let names = ProgramNames(program: { table[$0]?.1 }, parent: { table[$0]?.0 ?? 0 })
        XCTAssertEqual(names.user(for: 22), .init(name: "Claude Code", process: 20))
        XCTAssertEqual(names.user(for: 43), .init(name: "Claude Code", process: 40))
        XCTAssertEqual(names.user(for: 50).name, "python3.14 in Ghostty")
        XCTAssertEqual(names.user(for: 52).name, "python3.14 in Claude Code")
        XCTAssertEqual(names.user(for: 60).name, "python3.14")
        XCTAssertEqual(names.user(for: 12).name, "zsh")
        XCTAssertEqual(names.user(for: 71), .init(name: "Google Chrome Beta", process: 70))
        XCTAssertEqual(names.user(for: 90).name, "swift-build", "Xcode itself may not be open")
        XCTAssertEqual(names.user(for: 91).name, "Xcode")
        XCTAssertEqual(names.user(for: 80).name, "python3.14")
        XCTAssertEqual(names.user(for: 999).name, "another program")

        let uvCache = URL(fileURLWithPath: "/Users/a/.cache/uv")
        func open(_ pids: [pid_t]) -> String? {
            OpenFiles(uses: pids.map { .init(user: names.user(for: $0), path: "/Users/a/.cache/uv/x") }).user(of: uvCache)
        }
        XCTAssertNil(open([]))
        XCTAssertEqual(open([22]), "Claude Code")
        XCTAssertEqual(open([21, 22, 32, 42, 43]), "Claude Code (3 open)")
        XCTAssertEqual(open([22, 50]), "Claude Code and python3.14 in Ghostty")
        XCTAssertEqual(open([22, 50, 60]), "Claude Code, python3.14 and 1 more")
    }
}
