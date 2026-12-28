import AppKit
import CryptoKit
import Foundation
@preconcurrency import UserNotifications

/// Checks GitHub for a newer macToys, then downloads, verifies and installs it in place.
///
/// The repository also publishes other apps, so its "latest release" isn't necessarily macToys:
/// the newest macToys release is described by `updates/mactoys.json` on the repository's main
/// branch, written once the release is up (`Scripts/release-files.sh` makes it). Releases are
/// compared by build number, since letter releases (1.0.9-b) keep the version they fix.
///
/// The release's `SHA256SUMS` must carry a valid Ed25519 signature (`SHA256SUMS.sig`, made by
/// `Scripts/release-signing.swift`) from the key below, and the DMG must match its checksum, so
/// only releases signed with the macToys key are installed. The new app replaces this one after it
/// quits, then opens. The only requests go to GitHub, with nothing that identifies you or your Mac.
@MainActor
final class Updater: ObservableObject {
    struct Release: Equatable {
        /// As released: "1.0.10", or "1.0.9-b" for a letter release.
        let version: String
        let build: Int
        let notes: String
        let page: URL
        let dmg: URL
        let dmgName: String
        let sums: URL
        let signature: URL
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(Release)
        case downloading(Double)
        case installing
        case failed(String)
    }

    @Published private(set) var state = State.idle
    /// Called when an automatic check finds a release not announced before (for the notification).
    var onFoundAutomatically: ((Release) -> Void)?

    /// Public half of ~/.mactoys/update-signing.key.
    nonisolated static let publicKey = "1D3JQ7dSzJEQodP6UQ4xqRSTZUl0CXuU28oq7jWj+A4="
    static let repository = "https://github.com/atikulmunna/things-nobody-asked-for"
    /// Served as a plain file, so it isn't limited like GitHub's API (60 anonymous requests an
    /// hour, shared by everyone behind one address).
    static let defaultFeed = URL(string: "https://raw.githubusercontent.com/atikulmunna/things-nobody-asked-for/main/updates/mactoys.json")!

    /// MACTOYS_UPDATE_FEED=<url>, for testing: read the manifest there, with the release's files
    /// next to it, check two seconds after launch, and post no notifications.
    /// MACTOYS_UPDATE_INSTALL=1 with it: install what it finds straight away.
    static let testFeed = ProcessInfo.processInfo.environment["MACTOYS_UPDATE_FEED"].flatMap(URL.init(string:))
    private static let testInstall = ProcessInfo.processInfo.environment["MACTOYS_UPDATE_INSTALL"] != nil

    static var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    static var currentBuild: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0 }

    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private var progressObservation: NSKeyValueObservation?

    var checksAutomatically: Bool { defaults.object(forKey: "checkForUpdates") as? Bool ?? true }

    var available: Release? {
        if case .available(let release) = state { return release }
        return nil
    }

    var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing: true
        default: false
        }
    }

    /// Checks shortly after launch, then whenever a day has passed since the last check, while
    /// automatic checks are on. The hourly look at the clock costs nothing, and copes with sleep
    /// and restarts better than waiting 24 hours would.
    func startAutomaticChecks() {
        guard timer == nil else { return }
        let test = Self.testFeed != nil
        DispatchQueue.main.asyncAfter(deadline: .now() + (test ? 2 : 20)) { [weak self] in self?.checkIfDue() }
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
        timer.tolerance = 600
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func checkIfDue() {
        if Self.testFeed == nil {
            guard checksAutomatically else { return }
            if let last = defaults.object(forKey: "lastUpdateCheck") as? Date, Date().timeIntervalSince(last) < 24 * 3600 { return }
        }
        Task {
            await check(quietly: true)
            if Self.testInstall, available != nil { await install() }
        }
    }

    func check(quietly: Bool = false) async {
        guard !isBusy, available == nil || !quietly else { return }
        state = .checking
        do {
            let release = try await Self.fetchLatest()
            if Self.testFeed == nil { defaults.set(Date(), forKey: "lastUpdateCheck") }
            state = release.map(State.available) ?? .upToDate
            // Automatic checks announce each new release once.
            if quietly, let release, Self.testFeed == nil, defaults.integer(forKey: "announcedUpdate") != release.build {
                defaults.set(release.build, forKey: "announcedUpdate")
                onFoundAutomatically?(release)
            }
        } catch {
            NSLog("macToys: update check failed: \(error)")
            state = quietly ? .idle : .failed("Couldn't check for updates. \(error.localizedDescription)")
        }
    }

    func install() async {
        guard let release = available else { return }
        state = .downloading(0)
        do {
            // ".noindex": Spotlight skips the folder, so LaunchServices doesn't register the copy inside.
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("macToys Update \(release.build).noindex")
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            do {
                let sums = try await Self.fetch(release.sums)
                let signature = try await Self.fetch(release.signature)
                try Self.verify(sums, signature: signature)
                let expected = try Self.checksum(of: release.dmgName, in: sums)

                let dmg = try await download(release.dmg, to: folder.appendingPathComponent(release.dmgName))
                guard try Self.sha256(of: dmg) == expected else { throw UpdateError.corrupt }

                state = .installing
                let app = try await Self.copyApp(fromDiskImage: dmg, into: folder)
                try Self.checkBundle(app, build: release.build)
                try replaceAndRelaunch(with: app, release: release, folder: folder)
            } catch {
                // Unpacking registers the copy with LaunchServices: take it out before deleting it.
                let unpacked = folder.appendingPathComponent("macToys.app")
                if FileManager.default.fileExists(atPath: unpacked.path) {
                    _ = try? await Self.run(Self.lsregister, ["-u", unpacked.path])
                }
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        } catch {
            NSLog("macToys: update failed: \(error)")
            state = .failed("Couldn't install the update. \(error.localizedDescription)")
        }
    }

    /// After an update reopened macToys: true if this is still the old copy (macOS didn't let the
    /// new one replace it), with the reason in `state`.
    func finishPendingInstall() -> Bool {
        guard let pending = defaults.object(forKey: "updateInstalling") as? Int else { return false }
        defaults.removeObject(forKey: "updateInstalling")
        guard Self.currentBuild < pending else { return false }
        state = .failed("The update couldn't replace macToys where it is. Download the new version from GitHub and drag it into Applications.")
        return true
    }

    // MARK: Checking

    private struct Manifest: Decodable {
        let version: String
        let build: Int
        let tag: String
        let dmg: String
        let notes: String?
    }

    /// The newest release if it's newer than this app, else nil.
    private static func fetchLatest() async throws -> Release? {
        let manifest: Manifest
        do {
            manifest = try JSONDecoder().decode(Manifest.self, from: try await fetch(testFeed ?? defaultFeed))
        } catch let error as UpdateError {
            throw error
        } catch {
            throw UpdateError.unreadable
        }
        // Only names, so the URLs below stay on GitHub's release downloads.
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        guard manifest.tag.unicodeScalars.allSatisfy(safe.contains), manifest.dmg.unicodeScalars.allSatisfy(safe.contains),
              manifest.dmg.hasSuffix(".dmg")
        else { throw UpdateError.unreadable }
        guard manifest.build > currentBuild else { return nil }

        let files = testFeed?.deletingLastPathComponent() ?? URL(string: "\(repository)/releases/download/\(manifest.tag)/")!
        return Release(version: manifest.version, build: manifest.build, notes: manifest.notes ?? "",
                       page: URL(string: "\(repository)/releases/tag/\(manifest.tag)")!,
                       dmg: files.appendingPathComponent(manifest.dmg), dmgName: manifest.dmg,
                       sums: files.appendingPathComponent("SHA256SUMS"),
                       signature: files.appendingPathComponent("SHA256SUMS.sig"))
    }

    private static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("macToys-Updater", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 403 || status == 429 { throw UpdateError.rateLimited }
        if status == 404, url == defaultFeed { throw UpdateError.noFeed }
        guard status == 200 else { throw UpdateError.server }
        return data
    }

    // MARK: Verifying

    nonisolated static func verify(_ sums: Data, signature: Data, publicKey: String = publicKey) throws {
        guard let keyData = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              let text = String(data: signature, encoding: .utf8),
              let signatureData = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              key.isValidSignature(signatureData, for: sums)
        else { throw UpdateError.unsigned }
    }

    nonisolated static func checksum(of file: String, in sums: Data) throws -> String {
        for line in String(decoding: sums, as: UTF8.self).split(separator: "\n") {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            if fields.count == 2, fields[1] == file { return String(fields[0]).lowercased() }
        }
        throw UpdateError.incomplete
    }

    nonisolated static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The same app, and the build the manifest promised (so an old release can't come back as new).
    private static func checkBundle(_ app: URL, build: Int) throws {
        let bundle = Bundle(url: app)
        guard bundle?.bundleIdentifier == Bundle.main.bundleIdentifier,
              let found = (bundle?.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init),
              found == build, found > currentBuild
        else { throw UpdateError.corrupt }
    }

    // MARK: Installing

    private func download(_ url: URL, to destination: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
            request.setValue("macToys-Updater", forHTTPHeaderField: "User-Agent")
            let task = URLSession.shared.downloadTask(with: request) { temporary, response, error in
                if let error { return continuation.resume(throwing: error) }
                guard let temporary, (response as? HTTPURLResponse)?.statusCode == 200 else {
                    return continuation.resume(throwing: UpdateError.server)
                }
                do {
                    try FileManager.default.moveItem(at: temporary, to: destination)
                    continuation.resume(returning: destination)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
            progressObservation = task.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
                let fraction = progress.fractionCompleted
                Task { @MainActor in
                    if case .downloading = self?.state { self?.state = .downloading(fraction) }
                }
            }
            task.resume()
        }
    }

    private static func copyApp(fromDiskImage dmg: URL, into folder: URL) async throws -> URL {
        let mount = folder.appendingPathComponent("mount")
        let app = folder.appendingPathComponent("macToys.app")
        try await run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, dmg.path])
        do {
            try await run("/usr/bin/ditto", [mount.appendingPathComponent("macToys.app").path, app.path])
        } catch {
            _ = try? await run("/usr/bin/hdiutil", ["detach", mount.path, "-quiet"])
            throw error
        }
        _ = try? await run("/usr/bin/hdiutil", ["detach", mount.path, "-quiet"])
        return app
    }

    private static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    @discardableResult
    private static func run(_ tool: String, _ arguments: [String]) async throws -> Int32 {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw UpdateError.installFailed }
            return process.terminationStatus
        }.value
    }

    /// Quits, then a small script swaps the app bundle (keeping the old one if the copy fails),
    /// deletes the download (unregistering the unpacked copy, which LaunchServices noticed), and
    /// opens macToys again.
    private func replaceAndRelaunch(with app: URL, release: Release, folder: URL) throws {
        let current = Bundle.main.bundleURL
        guard FileManager.default.isWritableFile(atPath: current.deletingLastPathComponent().path) else {
            // Not allowed to write there (a standard account and /Applications, or macToys opened
            // straight from the disk image): let the person drag it over themselves.
            NSWorkspace.shared.open(folder.appendingPathComponent(release.dmgName))
            state = .failed("macToys can't replace itself in \(current.deletingLastPathComponent().path). The new version is open in Finder: drag it into Applications.")
            return
        }
        try Self.relaunchProcess(dest: current.path, newApp: app.path, folder: folder.path).run()
        defaults.set(release.build, forKey: "updateInstalling")
        NSApp.terminate(nil)
    }

    /// After this process quits: swap in `newApp`, delete `folder`, then reopen macToys through
    /// launchd (a one-shot job in your session), so it starts the way the Dock or Finder would
    /// start it rather than as a leftover of the old copy.
    private static func relaunchProcess(dest: String, newApp: String, folder: String) -> Process {
        let label = "io.github.atikulmunna.mactoys.relaunch"
        let script = """
        while kill -0 "$OLD_PID" 2>/dev/null; do sleep 0.2; done
        backup="$DEST.previous"
        rm -rf "$backup"
        if mv "$DEST" "$backup"; then
          if ditto "$NEW" "$DEST"; then rm -rf "$backup"; else rm -rf "$DEST"; mv "$backup" "$DEST"; fi
        fi
        xattr -dr com.apple.quarantine "$DEST" 2>/dev/null
        "$LSREGISTER" -u "$NEW" 2>/dev/null
        rm -rf "$FOLDER"
        sleep 1
        plist="${TMPDIR:-/tmp}/\(label).plist"
        cat > "$plist" <<PLIST
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
          <key>Label</key><string>\(label)</string>
          <key>ProgramArguments</key><array><string>/usr/bin/open</string><string>$DEST</string></array>
          <key>RunAtLoad</key><true/>
        </dict></plist>
        PLIST
        launchctl bootout "gui/$(id -u)/\(label)" 2>/dev/null
        launchctl bootstrap "gui/$(id -u)" "$plist" || open "$DEST"
        sleep 10
        launchctl bootout "gui/$(id -u)/\(label)" 2>/dev/null
        rm -f "$plist"
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.environment = ["OLD_PID": String(ProcessInfo.processInfo.processIdentifier), "DEST": dest,
                               "NEW": newApp, "FOLDER": folder, "LSREGISTER": lsregister, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                               "TMPDIR": NSTemporaryDirectory()]
        return process
    }

    enum UpdateError: LocalizedError {
        case server, rateLimited, noFeed, unreadable, incomplete, unsigned, corrupt, installFailed

        var errorDescription: String? {
            switch self {
            case .server: "GitHub didn't answer. Check your internet connection."
            case .rateLimited: "GitHub is limiting requests from your network right now. Try again later."
            case .noFeed: "GitHub has no update information for macToys yet."
            case .unreadable: "The update information on GitHub couldn't be read."
            case .incomplete: "The release is missing its download or checksums."
            case .unsigned: "The release isn't signed with macToys' key, so it wasn't installed."
            case .corrupt: "The download didn't match the release."
            case .installFailed: "Opening the downloaded disk image failed."
            }
        }
    }
}

/// "Check for Updates…" from the menus: says what it found, in an alert.
@MainActor
enum UpdatePrompt {
    /// `install`: called when you choose to install (it shows the progress, then installs).
    static func checkNow(_ updater: Updater, install: @escaping () -> Void) {
        Task {
            if updater.available == nil { await updater.check() }
            NSApp.activate()
            switch updater.state {
            case .available(let release):
                let alert = NSAlert()
                alert.messageText = "macToys \(release.version) is available"
                alert.informativeText = "You have \(Updater.currentVersion)."
                    + (release.notes.isEmpty ? "" : "\n\n" + release.notes)
                    + "\n\nmacToys quits, updates and reopens by itself in a few seconds. Your settings stay as they are."
                alert.addButton(withTitle: "Install and Reopen")
                alert.addButton(withTitle: "Later")
                alert.addButton(withTitle: "What's New")
                switch alert.runModal() {
                case .alertFirstButtonReturn: install()
                case .alertThirdButtonReturn: NSWorkspace.shared.open(release.page)
                default: break
                }
            case .upToDate:
                show("You're up to date", "macToys \(Updater.currentVersion) is the latest version.")
            case .failed(let reason):
                show("Couldn't check for updates", reason)
            default:
                break
            }
        }
    }

    private static func show(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }
}

/// "macToys 1.0.10 is available" in Notification Center, from the daily check, with Install.
/// Permission is asked for the first time there's something to say, not at launch.
@MainActor
final class UpdateNotifier: NSObject, UNUserNotificationCenterDelegate {
    var onInstall: (() -> Void)?
    var onOpen: (() -> Void)?

    func setUp() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let install = UNNotificationAction(identifier: "install", title: "Install", options: [])
        center.setNotificationCategories([UNNotificationCategory(identifier: "update", actions: [install], intentIdentifiers: [])])
    }

    func post(_ release: Updater.Release) {
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = "macToys \(release.version) is available"
        content.body = release.notes.isEmpty ? "You have \(Updater.currentVersion). Install it to update and reopen macToys." : release.notes
        content.categoryIdentifier = "update"
        let request = UNNotificationRequest(identifier: "update/\(release.build)", content: content, trigger: nil)
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            center.add(request) { error in
                if let error { NSLog("macToys: update notification not shown: \(error)") }
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let install = response.actionIdentifier == "install"
        DispatchQueue.main.async {
            MainActor.assumeIsolated { install ? self.onInstall?() : self.onOpen?() }
        }
        completionHandler()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
