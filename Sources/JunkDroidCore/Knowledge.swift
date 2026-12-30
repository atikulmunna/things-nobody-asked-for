import Foundation

/// What can't be worked out from names alone: which app a plainly named folder belongs to, which
/// names are macOS's own, and which caches are slow to get back.
enum Knowledge {
    struct KnownApp: Sendable {
        var name: String
        /// Bundle IDs, or prefixes of them ("com.jetbrains" covers every JetBrains app).
        var ids: [String]
        /// Folder names it uses besides its bundle IDs.
        var folders: [String] = []
    }

    static let apps: [KnownApp] = [
        KnownApp(name: "Arc", ids: ["company.thebrowser.Browser"], folders: ["Arc"]),
        KnownApp(name: "Vivaldi", ids: ["com.vivaldi.Vivaldi"], folders: ["Vivaldi"]),
        KnownApp(name: "Microsoft Edge", ids: ["com.microsoft.edgemac"], folders: ["Microsoft Edge"]),
        KnownApp(name: "Opera", ids: ["com.operasoftware.Opera"]),
        KnownApp(name: "Google Chrome", ids: ["com.google.Chrome"]),
        KnownApp(name: "Brave", ids: ["com.brave.Browser"], folders: ["BraveSoftware"]),
        KnownApp(name: "Firefox", ids: ["org.mozilla.firefox"], folders: ["Firefox", "Mozilla"]),
        KnownApp(name: "Visual Studio Code", ids: ["com.microsoft.VSCode"], folders: ["Code"]),
        KnownApp(name: "VS Code Insiders", ids: ["com.microsoft.VSCodeInsiders"], folders: ["Code - Insiders"]),
        KnownApp(name: "Cursor", ids: ["com.todesktop.230313mzl4w4u92"], folders: ["Cursor"]),
        KnownApp(name: "Slack", ids: ["com.tinyspeck.slackmacgap"], folders: ["Slack"]),
        KnownApp(name: "Discord", ids: ["com.hnc.Discord"], folders: ["discord"]),
        KnownApp(name: "Spotify", ids: ["com.spotify.client"], folders: ["Spotify"]),
        KnownApp(name: "Zoom", ids: ["us.zoom.xos"], folders: ["zoom.us"]),
        KnownApp(name: "Notion", ids: ["notion.id"], folders: ["Notion"]),
        KnownApp(name: "Figma", ids: ["com.figma.Desktop"], folders: ["Figma"]),
        KnownApp(name: "Obsidian", ids: ["md.obsidian"], folders: ["obsidian"]),
        KnownApp(name: "Postman", ids: ["com.postmanlabs.mac"], folders: ["Postman"]),
        KnownApp(name: "Steam", ids: ["com.valvesoftware.steam"], folders: ["Steam"]),
        KnownApp(name: "OBS", ids: ["com.obsproject.obs-studio"], folders: ["obs-studio"]),
        KnownApp(name: "Sublime Text", ids: ["com.sublimetext.4", "com.sublimetext.3"], folders: ["Sublime Text", "Sublime Text 3"]),
        KnownApp(name: "Docker", ids: ["com.docker.docker", "com.docker.install", "com.electron.dockerdesktop"],
                 folders: ["Docker Desktop", "docker-secrets-engine"]),
        KnownApp(name: "ChatGPT", ids: ["com.openai.codex", "com.openai.chat"], folders: ["Codex", "OpenAI"]),
        KnownApp(name: "Claude", ids: ["com.anthropic.claudefordesktop"], folders: ["Claude"]),
        KnownApp(name: "Boring Notch", ids: ["theboringteam.boringnotch"], folders: ["boringNotch"]),
        KnownApp(name: "Free Download Manager", ids: ["org.freedownloadmanager.fdm6", "com.softdeluxe"], folders: ["Softdeluxe"]),
        KnownApp(name: "Proton VPN", ids: ["ch.protonvpn.mac"]),
        KnownApp(name: "JetBrains", ids: ["com.jetbrains"], folders: ["JetBrains"]),
        KnownApp(name: "Google", ids: ["com.google"], folders: ["Google"]),
    ]

    static let byFolder: [String: KnownApp] = Dictionary(
        apps.flatMap { app in app.folders.map { ($0.lowercased(), app) } }, uniquingKeysWith: { first, _ in first })

    /// The known app for a bundle ID or anything under it, longest match first. Vendor-wide entries
    /// ("com.google") say nothing about which app it was, so they don't count here.
    static func app(forID id: String) -> KnownApp? {
        let id = id.lowercased()
        var best: (app: KnownApp, length: Int)?
        for app in apps {
            for known in app.ids where known.split(separator: ".").count > 2 || !known.hasPrefix("com.") {
                let known = known.lowercased()
                if id == known || id.hasPrefix(known + "."), known.count > best?.length ?? 0 { best = (app, known.count) }
            }
        }
        return best?.app
    }

    /// Folders that several apps from one vendor share. The apps' own folders are inside.
    static let vendorFolders: [String: [(prefix: String, name: String, id: String)]] = [
        "Google": [
            ("Chrome", "Google Chrome", "com.google.Chrome"),
            ("Chrome Beta", "Google Chrome Beta", "com.google.Chrome.beta"),
            ("Chrome Dev", "Google Chrome Dev", "com.google.Chrome.dev"),
            ("Chrome Canary", "Google Chrome Canary", "com.google.Chrome.canary"),
            ("DriveFS", "Google Drive", "com.google.drivefs"),
        ],
        "BraveSoftware": [
            ("Brave-Browser", "Brave", "com.brave.Browser"),
            ("Brave-Browser-Beta", "Brave Beta", "com.brave.Browser.beta"),
            ("Brave-Browser-Nightly", "Brave Nightly", "com.brave.Browser.nightly"),
        ],
        "JetBrains": [
            ("PyCharm*", "PyCharm", "com.jetbrains.pycharm"),
            ("IntelliJIdea*", "IntelliJ IDEA", "com.jetbrains.intellij"),
            ("IdeaIC*", "IntelliJ IDEA CE", "com.jetbrains.intellij"),
            ("WebStorm*", "WebStorm", "com.jetbrains.WebStorm"),
            ("GoLand*", "GoLand", "com.jetbrains.goland"),
            ("CLion*", "CLion", "com.jetbrains.CLion"),
            ("DataGrip*", "DataGrip", "com.jetbrains.datagrip"),
            ("PhpStorm*", "PhpStorm", "com.jetbrains.PhpStorm"),
            ("RubyMine*", "RubyMine", "com.jetbrains.rubymine"),
            ("RustRover*", "RustRover", "com.jetbrains.rustrover"),
            ("Rider*", "Rider", "com.jetbrains.rider"),
        ],
    ]

    static func vendorEntry(_ child: String, in vendor: String) -> (name: String, id: String)? {
        for entry in vendorFolders[vendor] ?? [] {
            if entry.prefix.hasSuffix("*") {
                let stem = entry.prefix.dropLast()
                if child.hasPrefix(stem), child.dropFirst(stem.count).first?.isNumber == true { return (entry.name, entry.id) }
            } else if child == entry.prefix {
                return (entry.name, entry.id)
            }
        }
        return nil
    }

    /// macOS's own folders that don't say so in their name.
    static let systemNames: Set<String> = Set([
        "AddressBook", "Animoji", "AppAnalytics", "Assistant", "Automator", "Baseband", "ByHost", "CallHistoryDB",
        "CallHistoryTransactions", "Categories", "CloudDocs", "CloudKit", "ContextStoreAgent", "CoreSimulator", "CrashReporter",
        "default.store", "default.store-shm", "default.store-wal", "DiagnosticReports", "DifferentialPrivacy", "DiscRecording.log",
        "DiskImages", "Dock", "FaceTime", "FamilyCircle", "familycircled", "FileProvider", "fsck_hfs.log", "GameKit", "GeoServices",
        "homeenergyd", "icdd", "iCloud", "IntelligenceFlow", "Knowledge", "locationaccessstored", "loginwindow", "MobileSync",
        "Music", "networkserviceproxy", "no_backup", "PassKit", "PhotosSearch.aapbz", "PhotosUpgrade.aapbz", "pbs",
        "PrivacyPreservingMeasurement", "sharedfilelistd", "SiriTTSService", "SyncServices", "TokenBucketRateLimiter",
        "videosubscriptionsd", "Xcode",
    ].map { $0.lowercased() })

    static func isSystem(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("com.apple.") || lower == "com.apple" || lower.contains(".com.apple.")
            || lower.hasPrefix("systemgroup.") || lower.contains("group.is.workflow") || lower.hasPrefix("is.workflow.")
            || lower.contains("tvappservices") || lower.hasPrefix(".")
            || systemNames.contains(lower)
    }

    /// Whether macOS ships a framework, daemon or app by this name.
    static func macOSShips(_ name: String) -> Bool {
        let paths: [String] = ["/System/Library/PrivateFrameworks/\(name).framework", "/System/Library/Frameworks/\(name).framework",
         "/usr/libexec/\(name)", "/usr/sbin/\(name)", "/System/Library/CoreServices/\(name).app",
         "/System/Applications/\(name).app", "/System/Applications/Utilities/\(name).app"]
        return paths.contains { (path: String) in access(path, F_OK) == 0 }
    }

    /// Libraries, runtimes and command-line tools. There's no app to look for, so its absence means nothing.
    static let sharedIDs = ["net.java", "org.python", "org.swift", "org.sparkle-project", "io.sentry", "com.vercel",
                            "com.android", "com.jetbrains.jbr", "tectonicproject", "org.llvm", "com.github.git-credential-manager"]
    static func isSharedID(_ id: String) -> Bool {
        let id = id.lowercased()
        return sharedIDs.contains { id == $0 || id.hasPrefix($0 + ".") }
    }
    static let sharedNames: Set<String> = ["pip", "homebrew", "kotlin", "ultralytics", "jna", "node-gyp", "next-swc", "sentrycrash",
                                           "chrome_crashpad_handler", "chromium", "microsoft", "virtualenv", "pypoetry", "yarn", "typescript"]

    /// Reverse-domain prefixes many unrelated developers use, so sharing one doesn't make two apps related.
    static let hostingPrefixes: Set<String> = ["io.github", "com.github", "dev.local", "com.electron", "com.todesktop", "local", "test"]

    /// Too common in app names to identify one.
    static let genericWords: Set<String> = ["browser", "desktop", "studio", "download", "manager", "free", "microsoft", "google",
                                            "swift", "code", "visual", "claude", "helper", "agent", "apple", "music", "player"]
    static let genericTails: Set<String> = ["mac", "macos", "app", "desktop", "helper", "agent", "client", "browser", "shipit", "macsys"]

    /// Caches holding big downloads. They do come back, but only by downloading again.
    static let slowCaches: [String: String] = [
        "fastembed": "Downloaded embedding models", "roboflow": "Downloaded models", "torch": "Downloaded models",
        "whisper": "Downloaded models", "huggingface": "Downloaded models", "codex-runtimes": "Downloaded runtimes for Codex",
        "ms-playwright": "Downloaded test browsers", "puppeteer": "Downloaded test browsers", "cypress": "Downloaded test browsers",
        "kagglehub": "Downloaded datasets and models", "llama.cpp": "Downloaded models", "clip": "Downloaded models",
        "wandb": "Downloaded artifacts", "tensorflow_datasets": "Downloaded datasets", "suno": "Downloaded models",
    ]

    /// Package managers' and compilers' caches: known to be only downloads and build files, and full of
    /// other people's sample documents, so there's no point looking for personal files in them.
    static let toolCaches: Set<String> = ["uv", "pip", "homebrew", "_cacache", "_npx", "deriveddata", "node-gyp", "org.swift.swiftpm",
                                          "next-swc", "yarn", "pnpm", "go-build", "deno", "bun", "pre-commit", "ccache", "sccache", "gradle",
                                          "cocoapods", "typescript", "electron", "codex-runtimes", "ms-playwright", "puppeteer", "cypress",
                                          "tectonicproject.tectonic", "python", "swift-frontend"]

    static let cacheNotes: [String: String] = [
        "uv": "Python packages, downloaded again when needed", "pip": "Python packages, downloaded again when needed",
        "homebrew": "Installer downloads", "_cacache": "npm packages, downloaded again when needed",
        "_npx": "Tools run with npx, downloaded again when needed", "deriveddata": "Xcode build files",
        "node-gyp": "Node headers for building add-ons", "org.swift.swiftpm": "Swift packages",
        "python": "Compiled files, made again when needed", "claude-cli-nodejs": "Connector logs",
        "tectonicproject.tectonic": "TeX packages, downloaded again when needed",
    ]

    static let displayNames: [String: String] = [
        "_cacache": "npm", "_npx": "npx", "claude-cli-nodejs": "Claude Code", "tectonicproject.tectonic": "Tectonic", "deriveddata": "Xcode DerivedData", "org.swift.swiftpm": "Swift Package Manager",
        "python": "Python", "node-gyp": "node-gyp",
    ]
}
