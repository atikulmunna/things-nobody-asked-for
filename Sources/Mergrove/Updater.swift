import AppKit
import CryptoKit

/// A newer Mergrove on GitHub.
struct Update: Equatable, Sendable {
    let version: String, build: Int, tag: String, file: String, notes: String
    var web: URL { URL(string: "https://github.com/\(Updater.repo)/releases/tag/\(tag)")! }
}

enum UpdateError: Error {
    case missing, unsigned, damaged, unopened
    var message: String {
        switch self {
        case .missing: "GitHub has no news about Mergrove's versions"
        case .unsigned: "The update isn't signed with Mergrove's key, so it wasn't installed"
        case .damaged: "The update arrived damaged, so it wasn't installed"
        case .unopened: "The update couldn't be unpacked"
        }
    }
}

/// Looks for a newer Mergrove and, if you want it, puts it in the place of this one.
///
/// The repository holds other apps too, so its latest release may be one of those. A small file on its main branch names the
/// newest Mergrove (`Scripts/release-files.sh` writes it). The checksums of a release are signed with Mergrove's own key, and
/// nothing is installed that doesn't fit them. All of this is public, so GitHub is asked without your login.
@MainActor @Observable
final class Updater {
    enum State: Equatable { case idle, checking, loading(Double), installing }
    /// The Mergrove that is running, where it looks for others and whose signature it trusts.
    struct Copy: Sendable {
        var version: String, build: Int, id: String, place: URL, feed: URL?, files: URL?, key: String
        static var running: Copy {
            func info(_ name: String) -> String { Bundle.main.object(forInfoDictionaryKey: name) as? String ?? "" }
            return Copy(version: info("CFBundleShortVersionString"), build: Int(info("CFBundleVersion")) ?? 0, id: Bundle.main.bundleIdentifier ?? "",
                        place: Bundle.main.bundleURL, feed: URL(string: info("UpdateFeed")), files: URL(string: info("UpdateFiles")), key: info("UpdateKey"))
        }
    }
    nonisolated static let repo = "atikulmunna/things-nobody-asked-for"

    private(set) var state = State.idle
    private(set) var found: Update?
    /// The question whether to install it is on screen.
    var asks = false
    /// Once a day, unless you turn it off.
    var byItself: Bool { didSet { defaults.set(byItself, forKey: "checksForUpdates") } }
    let running: Copy
    private let defaults: UserDefaults
    private let session: URLSession
    @ObservationIgnored var tell: (Notice) -> Void = { _ in }
    /// Swaps the apps once this one has quit. Tests put something else in its place.
    @ObservationIgnored var replace: (_ new: URL, _ folder: URL, _ build: Int) throws -> Void = { _, _, _ in }

    init(defaults: UserDefaults, network: URLSessionConfiguration = .ephemeral, running: Copy = .running) {
        self.defaults = defaults
        self.running = running
        byItself = defaults.object(forKey: "checksForUpdates") as? Bool ?? true
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = network.protocolClasses
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
        replace = { [unowned self] in try quit(for: $0, in: $1, build: $2) }
    }

    /// A copy without an address to look at, such as one in a test, can't be updated.
    var isAble: Bool { running.feed != nil && running.files != nil && !running.key.isEmpty }
    /// What the line at the bottom says meanwhile.
    var progress: (text: String, share: Double)? {
        switch state {
        case .loading(let share): ("Downloading Mergrove \(found?.version ?? "")", share)
        case .installing: ("Installing Mergrove \(found?.version ?? "")", 1)
        case .idle, .checking: nil
        }
    }

    // MARK: Looking

    /// Looks shortly after the start and then whenever a day has passed. An hourly glance at the clock copes with a Mac that sleeps.
    func keepLooking() async {
        guard isAble else { return }
        try? await Task.sleep(for: .seconds(20))
        while !Task.isCancelled {
            if isDue() { await check(quietly: true) }
            try? await Task.sleep(for: .seconds(3600))
        }
    }
    func isDue(_ now: Date = .now) -> Bool {
        guard byItself, let last = defaults.object(forKey: "updatesChecked") as? Date else { return byItself }
        return now.timeIntervalSince(last) >= 86_400 || last > now
    }
    /// From the menu: asks about the one already found, or looks for one.
    func ask() async { if found != nil { asks = true } else { await check() } }

    /// Quietly, only a new version is worth a word.
    func check(quietly: Bool = false) async {
        guard state == .idle, isAble else { return }
        state = .checking
        defer { state = .idle }
        do {
            let newest = try await newest()
            defaults.set(Date.now, forKey: "updatesChecked")
            found = newest.build > running.build ? newest : nil
            if found == nil { if !quietly { say("Mergrove \(running.version) is the newest version") } }
            else if quietly { tell(Notice(text: "Mergrove \(newest.version) is available. Click to update", passed: true, route: nil, offersUpdate: true)) }
            else { asks = true }
        } catch { if !quietly { say(Self.message(error), passed: false) } }
    }

    private struct Listed: Decodable, Sendable { let version: String, build: Int, tag: String, dmg: String, notes: String? }
    private func newest() async throws -> Update {
        guard let feed = running.feed else { throw UpdateError.missing }
        let answer = try await fetch(feed)
        guard let listed = try? JSONDecoder().decode(Listed.self, from: answer) else { throw GitHubError.unreadable }
        // They become part of an address, so they may only be names.
        guard listed.tag.wholeMatch(of: /mergrove-v[A-Za-z0-9.\-]+/) != nil, listed.dmg.wholeMatch(of: /[A-Za-z0-9.\-]+\.dmg/) != nil else { throw GitHubError.unreadable }
        return Update(version: String(listed.version.prefix(20)), build: listed.build, tag: listed.tag, file: listed.dmg, notes: String((listed.notes ?? "").prefix(600)))
    }
    private func fetch(_ link: URL) async throws -> Data {
        guard let (data, answer) = try? await session.data(from: link) else { throw GitHubError.offline }
        try Self.expect(answer)
        return data
    }
    private static func expect(_ answer: URLResponse) throws {
        let status = (answer as? HTTPURLResponse)?.statusCode
        if status != 200 { throw status == 404 ? UpdateError.missing : GitHubError(status: status) as any Error }
    }
    private static func message(_ error: any Error) -> String {
        (error as? UpdateError)?.message ?? (error as? GitHubError)?.message ?? "The update didn't work: \(error.localizedDescription)"
    }
    private func say(_ text: String, passed: Bool = true) { tell(Notice(text: text, passed: passed, route: nil)) }

    // MARK: Installing

    func install() async {
        guard let update = found, let files = running.files, state == .idle else { return }
        state = .loading(0)
        // Spotlight leaves a folder with this ending alone.
        let folder = FileManager.default.temporaryDirectory.appending(path: "Mergrove Update \(update.build).noindex"), image = folder.appending(path: update.file)
        do {
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let place = files.appending(path: update.tag)
            let sums = try await fetch(place.appending(path: "SHA256SUMS")), signature = try await fetch(place.appending(path: "SHA256SUMS.sig"))
            let wanted = try Self.checksum(of: update.file, in: sums, signature: signature, key: running.key)
            try await download(place.appending(path: update.file), to: image)
            guard try await Self.checksum(of: image) == wanted else { throw UpdateError.damaged }
            state = .installing
            let app = try await Self.unpack(image, in: folder), info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
            // An old release can't come back as a new one, and another app can't come in its place.
            guard info?["CFBundleIdentifier"] as? String == running.id, info?["CFBundleVersion"] as? String == "\(update.build)", update.build > running.build else { throw UpdateError.damaged }
            guard FileManager.default.isWritableFile(atPath: running.place.deletingLastPathComponent().path) else {
                // Opened straight from the disk image, or no right to change Applications.
                NSWorkspace.shared.open(image)
                state = .idle
                return say("Mergrove can't replace itself here. Drag the new one into Applications", passed: false)
            }
            try replace(app, folder, update.build)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            say(Self.message(error), passed: false)
        }
        // Reached only if Mergrove is still here.
        state = .idle
    }

    private func download(_ link: URL, to place: URL) async throws {
        let meter = Meter { share in Task { @MainActor in if case .loading(let known) = self.state, share - known >= 0.01 { self.state = .loading(min(share, 1)) } } }
        guard let (file, answer) = try? await session.download(from: link, delegate: meter) else { throw GitHubError.offline }
        defer { try? FileManager.default.removeItem(at: file) }
        try Self.expect(answer)
        try FileManager.default.moveItem(at: file, to: place)
    }

    /// The checksum a release gives for one of its files, if the list is signed with the key.
    nonisolated static func checksum(of file: String, in sums: Data, signature: Data, key: String) throws -> String {
        guard let key = Data(base64Encoded: key).flatMap({ try? Curve25519.Signing.PublicKey(rawRepresentation: $0) }),
              let signature = Data(base64Encoded: String(decoding: signature, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)),
              key.isValidSignature(signature, for: sums) else { throw UpdateError.unsigned }
        for line in String(decoding: sums, as: UTF8.self).split(separator: "\n") {
            let parts = line.split(separator: " ")
            if parts.count == 2, parts[1] == file { return parts[0].lowercased() }
        }
        throw UpdateError.damaged
    }
    @concurrent nonisolated static func checksum(of file: URL) async throws -> String {
        SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
    }

    /// Takes the app out of the disk image. Without the ending .app macOS doesn't take the copy for a second Mergrove.
    @concurrent nonisolated private static func unpack(_ image: URL, in folder: URL) async throws -> URL {
        let mount = folder.appending(path: "image").path, app = folder.appending(path: "Mergrove.new")
        try run("/usr/bin/hdiutil", "attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount, image.path)
        defer { try? run("/usr/bin/hdiutil", "detach", "-force", mount) }
        try run("/usr/bin/ditto", mount + "/Mergrove.app", app.path)
        return app
    }
    nonisolated private static func run(_ tool: String, _ words: String...) throws {
        let process = Process()
        process.executableURL = URL(filePath: tool); process.arguments = words
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        if process.terminationStatus != 0 { throw UpdateError.unopened }
    }

    // MARK: Taking its place

    /// Waits until Mergrove has quit, then swaps the two. The old one comes back if the new one can't be copied.
    nonisolated static let swap = """
        n=0
        while kill -0 "$OLD" 2>/dev/null; do
          n=$((n + 1)); if [ $n -gt 150 ]; then rm -rf "$FOLDER"; exit 1; fi
          sleep 0.2
        done
        rm -rf "$PLACE.previous"
        if mv "$PLACE" "$PLACE.previous"; then
          if ditto "$NEW" "$PLACE"; then rm -rf "$PLACE.previous"; else rm -rf "$PLACE"; mv "$PLACE.previous" "$PLACE"; fi
        fi
        rm -rf "$FOLDER"
        """
    /// Behind the other windows if you went on to something else meanwhile.
    nonisolated private static let reopen = """

        sleep 1
        open $BEHIND "$PLACE"
        """

    private func quit(for new: URL, in folder: URL, build: Int) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh"); process.arguments = ["-c", Self.swap + Self.reopen]
        process.environment = ["OLD": "\(ProcessInfo.processInfo.processIdentifier)", "PLACE": running.place.path, "NEW": new.path, "FOLDER": folder.path,
                               "BEHIND": NSApplication.shared.isActive ? "" : "-g", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        try process.run()
        defaults.set(build, forKey: "updating")
        // An open question or save panel would keep it from quitting.
        for window in NSApplication.shared.windows { if let sheet = window.attachedSheet { window.endSheet(sheet) } }
        NSApplication.shared.terminate(nil)
        process.terminate()
        defaults.removeObject(forKey: "updating")
        throw UpdateError.unopened
    }
    /// The first thing after a start: says how an update went that began before it.
    func arrive() {
        guard let build = defaults.object(forKey: "updating") as? Int else { return }
        defaults.removeObject(forKey: "updating")
        if running.build >= build { say("Mergrove \(running.version) is installed") }
        else { say("macOS didn't let Mergrove replace itself. Download the new one from GitHub and drag it into Applications", passed: false) }
    }
}
