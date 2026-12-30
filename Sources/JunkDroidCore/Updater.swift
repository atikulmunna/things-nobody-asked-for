import CryptoKit
import Foundation
import Observation

/// A newer JunkDroid on GitHub.
public struct Update: Equatable, Sendable {
    public var version: String, build: Int, tag: String, file: String, notes: String
    public var page: URL { URL(string: "https://github.com/atikulmunna/things-nobody-asked-for/releases/tag/\(tag)")! }

    public init(version: String, build: Int, tag: String, file: String, notes: String) {
        (self.version, self.build, self.tag, self.file, self.notes) = (version, build, tag, file, notes)
    }
}

public enum UpdateError: Error, CaseIterable {
    case offline, busy, missing, unreadable, unsigned, damaged, unopened, stuck

    public var message: String {
        switch self {
        case .offline: "Can't reach GitHub. Check your internet connection"
        case .busy: "GitHub can't answer right now. Try again later"
        case .missing: "GitHub has no news about JunkDroid's versions"
        case .unreadable: "GitHub's answer about JunkDroid's versions makes no sense"
        case .unsigned: "The update isn't signed with JunkDroid's key, so it wasn't installed"
        case .damaged: "The update arrived damaged, so it wasn't installed"
        case .unopened: "The update couldn't be unpacked"
        case .stuck: "JunkDroid couldn't quit to make room for the update"
        }
    }
}

/// Looks for a newer JunkDroid and, if you want it, puts it in the place of this one.
///
/// The repository holds other apps too, so its latest release may be one of those. A small file on its main
/// branch names the newest JunkDroid (`Scripts/release-files.sh` writes it). The checksums of a release are
/// signed with JunkDroid's own key, and nothing is installed that doesn't fit them. These are the app's only
/// requests to the internet, and they say nothing about you or your Mac.
@MainActor @Observable
public final class Updater {
    public enum State: Equatable, Sendable { case idle, checking, loading(Double), installing }

    /// One line for the window.
    public struct Notice: Equatable, Sendable {
        public var text: String
        public var isProblem = false
        /// It's about a new version, so it comes with a button.
        public var offersUpdate = false
    }

    /// The JunkDroid that is running, where it looks for others and whose signature it trusts.
    public struct Copy: Sendable {
        public var version: String, build: Int, id: String, place: URL, feed: URL?, files: URL?, key: String

        public init(version: String, build: Int, id: String, place: URL, feed: URL?, files: URL?, key: String) {
            (self.version, self.build, self.id, self.place, self.feed, self.files, self.key) = (version, build, id, place, feed, files, key)
        }

        public init(_ bundle: Bundle) {
            func info(_ name: String) -> String { bundle.object(forInfoDictionaryKey: name) as? String ?? "" }
            self.init(version: info("CFBundleShortVersionString"), build: Int(info("CFBundleVersion")) ?? 0, id: bundle.bundleIdentifier ?? "",
                      place: bundle.bundleURL, feed: URL(string: info("UpdateFeed")), files: URL(string: info("UpdateFiles")), key: info("UpdateKey"))
        }
    }

    public private(set) var state = State.idle
    public private(set) var found: Update?
    public var notice: Notice?
    /// The question whether to install it is on screen.
    public var asks = false
    /// Once a day, unless you turn it off.
    public var checksByItself: Bool { didSet { defaults.set(checksByItself, forKey: "checksForUpdates") } }
    public let running: Copy

    private let defaults: UserDefaults
    private let session: URLSession
    /// JunkDroid is moving files, or still offers Undo, so it can't quit yet.
    @ObservationIgnored public var isBusy: () -> Bool = { false }
    /// Asks the app to quit. If it returns, the app is still here.
    @ObservationIgnored public var quit: () -> Void = {}
    /// Shows the disk image when JunkDroid can't replace itself.
    @ObservationIgnored public var show: (URL) -> Void = { _ in }
    /// Swaps the apps once this one has quit. Tests put something else in its place.
    @ObservationIgnored public var replace: ((_ new: URL, _ folder: URL, _ build: Int) throws -> Void)?

    public init(running: Copy, defaults: UserDefaults = .standard, protocols: [AnyClass]? = nil) {
        self.running = running
        self.defaults = defaults
        checksByItself = defaults.object(forKey: "checksForUpdates") as? Bool ?? true
        let config = URLSessionConfiguration.ephemeral
        if let protocols { config.protocolClasses = protocols }
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.httpAdditionalHeaders = ["User-Agent": "JunkDroid-Updater"]
        session = URLSession(configuration: config)
    }

    /// A copy that names no address to look at, such as somebody's own build, can't be updated.
    public var isAble: Bool { running.feed != nil && running.files != nil && !running.key.isEmpty }

    /// What to say while it's working, and how far it is.
    public var progress: (text: String, share: Double)? {
        switch state {
        case .loading(let share): ("Downloading JunkDroid \(found?.version ?? "")…", share)
        case .installing: ("Installing JunkDroid \(found?.version ?? "")…", 1)
        case .idle, .checking: nil
        }
    }

    // MARK: Looking

    /// Looks shortly after the start and then whenever a day has passed. An hourly glance at the clock copes
    /// with a Mac that sleeps.
    public func keepLooking() async {
        guard isAble else { return }
        try? await Task.sleep(for: .seconds(20))
        while !Task.isCancelled {
            if isDue() { await check(quietly: true) }
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    public func isDue(_ now: Date = Date()) -> Bool {
        guard checksByItself, let last = defaults.object(forKey: "updatesChecked") as? Date else { return checksByItself }
        // A clock that was wrong once is no reason to stop for good.
        return now.timeIntervalSince(last) >= 86_400 || last > now
    }

    /// From the menu: asks about the one already found, or looks for one.
    public func ask() async {
        if found != nil { asks = true } else { await check() }
    }

    /// Quietly, only a new version is worth a word.
    public func check(quietly: Bool = false) async {
        guard state == .idle, isAble else { return }
        state = .checking
        defer { state = .idle }
        do {
            let newest = try await newest()
            defaults.set(Date(), forKey: "updatesChecked")
            found = newest.build > running.build ? newest : nil
            if found == nil {
                if !quietly { notice = Notice(text: "JunkDroid \(running.version) is the newest version") }
            } else if quietly {
                notice = Notice(text: "JunkDroid \(newest.version) is available", offersUpdate: true)
            } else {
                asks = true
            }
        } catch {
            if !quietly { report(error) }
        }
    }

    private struct Listed: Decodable { let version: String, build: Int, tag: String, dmg: String, notes: String? }

    private func newest() async throws -> Update {
        guard let feed = running.feed else { throw UpdateError.missing }
        let answer = try await fetch(feed)
        guard let listed = try? JSONDecoder().decode(Listed.self, from: answer) else { throw UpdateError.unreadable }
        // They become part of an address, so they may only be names.
        guard listed.tag.wholeMatch(of: #/junkdroid-v[A-Za-z0-9.\-]+/#) != nil, listed.dmg.wholeMatch(of: #/[A-Za-z0-9.\-]+\.dmg/#) != nil
        else { throw UpdateError.unreadable }
        return Update(version: String(listed.version.prefix(20)), build: listed.build, tag: listed.tag, file: listed.dmg,
                      notes: String((listed.notes ?? "").prefix(600)))
    }

    private func fetch(_ link: URL) async throws -> Data {
        guard let (data, answer) = try? await session.data(from: link) else { throw UpdateError.offline }
        try Self.expect(answer)
        return data
    }

    private static func expect(_ answer: URLResponse) throws {
        switch (answer as? HTTPURLResponse)?.statusCode {
        case 200: return
        case 404: throw UpdateError.missing
        default: throw UpdateError.busy
        }
    }

    private func report(_ error: any Error) {
        notice = Notice(text: (error as? UpdateError)?.message ?? "The update didn't work: \(error.localizedDescription)", isProblem: true)
    }

    // MARK: Installing

    public func install() async {
        guard let update = found, let files = running.files, state == .idle else { return }
        notice = nil
        state = .loading(0)
        // Spotlight leaves a folder with this ending alone.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("JunkDroid Update \(update.build).noindex")
        let image = folder.appendingPathComponent(update.file)
        do {
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let place = files.appendingPathComponent(update.tag)
            let sums = try await fetch(place.appendingPathComponent("SHA256SUMS"))
            let signature = try await fetch(place.appendingPathComponent("SHA256SUMS.sig"))
            let wanted = try Self.checksum(of: update.file, in: sums, signature: signature, key: running.key)
            try await download(place.appendingPathComponent(update.file), to: image)
            guard try await Self.checksum(of: image) == wanted else { throw UpdateError.damaged }

            state = .installing
            let app = try await Self.unpack(image, in: folder)
            let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
            // An old release can't come back as a new one, and another app can't come in its place.
            guard info?["CFBundleIdentifier"] as? String == running.id, info?["CFBundleVersion"] as? String == "\(update.build)",
                  update.build > running.build else { throw UpdateError.damaged }
            guard FileManager.default.isWritableFile(atPath: running.place.deletingLastPathComponent().path) else {
                // Opened straight from the disk image, or no right to change Applications.
                show(image)
                state = .idle
                notice = Notice(text: "JunkDroid can't replace itself here. Drag the new one into Applications", isProblem: true)
                return
            }
            while isBusy() { try await Task.sleep(for: .milliseconds(300)) }
            try (replace ?? swapAfterQuitting)(app, folder, update.build)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            report(error)
        }
        // Reached only if JunkDroid is still here.
        state = .idle
    }

    private func download(_ link: URL, to place: URL) async throws {
        let meter = Meter { [weak self] share in
            Task { @MainActor in
                if let self, case .loading(let known) = self.state, share - known >= 0.01 { self.state = .loading(min(share, 1)) }
            }
        }
        guard let (file, answer) = try? await session.download(from: link, delegate: meter) else { throw UpdateError.offline }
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

    nonisolated static func checksum(of file: URL) async throws -> String {
        SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
    }

    /// Takes the app out of the disk image. Without the ending .app macOS doesn't take the copy for a second JunkDroid.
    nonisolated private static func unpack(_ image: URL, in folder: URL) async throws -> URL {
        let mount = folder.appendingPathComponent("image").path, app = folder.appendingPathComponent("JunkDroid.new")
        try run("/usr/bin/hdiutil", "attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount, image.path)
        defer { try? run("/usr/bin/hdiutil", "detach", "-force", mount) }
        try run("/usr/bin/ditto", mount + "/JunkDroid.app", app.path)
        return app
    }

    nonisolated private static func run(_ tool: String, _ words: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = words
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw UpdateError.unopened }
    }

    // MARK: Taking its place

    /// Waits until JunkDroid has quit, then swaps the two. The old one comes back if the new one can't be copied.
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
    nonisolated private static let reopen = """

        sleep 1
        open "$PLACE"
        """

    private func swapAfterQuitting(new: URL, folder: URL, build: Int) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", Self.swap + Self.reopen]
        process.environment = ["OLD": "\(ProcessInfo.processInfo.processIdentifier)", "PLACE": running.place.path, "NEW": new.path,
                               "FOLDER": folder.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        try process.run()
        defaults.set(build, forKey: "updating")
        quit()
        process.terminate()
        defaults.removeObject(forKey: "updating")
        throw UpdateError.stuck
    }

    /// The first thing after a start: says how an update went that began before it.
    public func arrive() {
        guard let build = defaults.object(forKey: "updating") as? Int else { return }
        defaults.removeObject(forKey: "updating")
        notice = running.build >= build
            ? Notice(text: "JunkDroid \(running.version) is installed")
            : Notice(text: "macOS didn't let JunkDroid replace itself. Download the new one from GitHub and drag it into Applications", isProblem: true)
    }

    /// Shows a made-up new version, for looking at the window without one.
    public func pretend(_ update: Update) {
        found = update
        notice = Notice(text: "JunkDroid \(update.version) is available", offersUpdate: true)
    }
}

/// Follows a download.
private final class Meter: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @Sendable (Double) -> Void
    private var watch: NSKeyValueObservation?

    init(report: @escaping @Sendable (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        watch = task.progress.observe(\.fractionCompleted) { [report] progress, _ in report(progress.fractionCompleted) }
    }
}
