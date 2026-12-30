import AppKit
import JunkDroidCore
import SwiftUI

/// A file on its way into the droid (or back out, on undo).
struct Flight: Identifiable {
    static let duration = 0.62
    let id = UUID()
    var icon: NSImage?
    var symbol: String
    var start = Date()
    var seed: Double
    var outward = false
}

@MainActor
@Observable
final class AppModel {
    enum Page: String, CaseIterable, Identifiable {
        case caches = "Caches", leftovers = "Leftovers", docker = "Containers", uninstall = "Uninstall"
        var id: Self { self }
    }

    enum Phase: Equatable { case scanning, ready, cleaning, undoing, done }

    struct Outcome {
        var moved: [Cleaner.Moved] = []
        var failed: [Cleaner.Failure] = []
        /// Docker's build cache, deleted for good.
        var cleared: Int64?
        var problem: String?
        var bytes: Int64 { moved.reduce(0) { $0 + $1.bytes } }
    }

    var page = Page.caches
    private(set) var phase = Phase.scanning
    private(set) var phaseSince = Date()

    private(set) var caches: [CacheItem] = []
    private(set) var leftovers: [Leftover] = []
    private(set) var apps: [InstalledApp] = []
    private(set) var appSizes: [URL: Int64] = [:]
    private(set) var running: [String] = []

    /// nil when nothing that runs Docker is installed.
    private(set) var docker: DockerCache.State?
    private(set) var isOpeningDocker = false
    var isConfirmingDocker = false

    var pickedCaches: Set<URL> = []
    var pickedLeftovers: Set<URL> = []
    var pickedRelated: Set<URL> = []

    private(set) var chosenApp: InstalledApp?
    private(set) var related: [RelatedFile] = []
    private(set) var isFindingRelated = false
    /// Files of the chosen app that stay because they can't be replaced.
    private(set) var relatedKept: [URL] = []
    /// Another copy of the chosen app needs its files.
    private(set) var hasOtherCopy = false

    // What the cleaning scene shows.
    private(set) var flights: [Flight] = []
    private(set) var gulp = Date.distantPast
    private(set) var swallowed: Int64 = 0
    private(set) var scanningName = ""
    private(set) var outcome: Outcome?

    var includeProtected = UserDefaults.standard.bool(forKey: "includeProtected") {
        didSet {
            UserDefaults.standard.set(includeProtected, forKey: "includeProtected")
            rescan()
        }
    }
    /// Folders the user added to the keep list.
    private(set) var kept: [String] = Demo.isOn ? [] : UserDefaults.standard.stringArray(forKey: "keep") ?? []

    @ObservationIgnored private var scan: Task<Void, Never>?
    @ObservationIgnored private var dockerAnswer: Result<Int64, DockerCache.Problem>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let locations = Demo.isOn ? Demo.locations : .live

    init() {
        refreshRunning()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshRunning() }
            })
        }
    }

    // MARK: Rules

    var builtInKeep: [URL] { SafetyPolicy.defaultKeep(home: locations.home).filter { FileManager.default.fileExists(atPath: $0.path) } }

    private var policy: SafetyPolicy {
        SafetyPolicy(locations: locations, keep: SafetyPolicy.defaultKeep(home: locations.home) + kept.map { URL(fileURLWithPath: $0) },
                     ownBundle: Bundle.main.bundleURL)
    }

    private var cleaner: Cleaner {
        let running: @Sendable () -> [String] = { Demo.isOn ? Demo.running : AppModel.runningIDs() }
        return Demo.isOn ? Cleaner(policy: policy, running: running, trash: Demo.trash) : Cleaner(policy: policy, running: running)
    }

    nonisolated static func scanner(locations: Locations, policy: SafetyPolicy, includeProtected: Bool) -> JunkScanner {
        let apps = InstalledApp.all(in: locations.applicationFolders)
        let home = locations.home
        let tools = ["/opt/homebrew/bin", "/usr/local/bin"] + [".local/bin", ".cargo/bin", ".bun/bin", "go/bin"].map { home.appendingPathComponent($0).path }
        let matcher = OwnerMatcher(apps: apps, otherIDs: Demo.isOn ? [] : InstalledApp.otherIDs(library: locations.library), locate: { id in
            guard !Demo.isOn, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
                  FileManager.default.fileExists(atPath: url.path), !url.path.contains("/.Trash/") else { return nil }
            return url
        }, hasTool: { name in
            tools.contains { FileManager.default.isExecutableFile(atPath: "\($0)/\(name.lowercased())") }
        })
        return JunkScanner(locations: locations, matcher: matcher, policy: policy, includeProtected: includeProtected, openFiles: OpenFiles.now())
    }

    func keep(_ url: URL) {
        guard !kept.contains(url.path) else { return }
        kept.append(url.path)
        saveKept()
        withAnimation(.snappy) {
            caches.removeAll { policy.keepRefusal(for: $0.url) != nil }
            for index in leftovers.indices { leftovers[index].files.removeAll { policy.keepRefusal(for: $0.url) != nil } }
            leftovers.removeAll { $0.files.isEmpty }
            related.removeAll { policy.keepRefusal(for: $0.file.url) != nil }
        }
        dropStalePicks()
    }

    func stopKeeping(_ path: String) {
        kept.removeAll { $0 == path }
        saveKept()
        rescan()
    }

    private func saveKept() { if !Demo.isOn { UserDefaults.standard.set(kept, forKey: "keep") } }

    // MARK: Running apps

    nonisolated static func runningIDs() -> [String] { NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier) }

    private func refreshRunning() {
        running = Demo.isOn ? Demo.running : Self.runningIDs()
        for item in caches where isBusy(item) { pickedCaches.remove(item.url) }
    }

    func isOpen(_ owners: [String]) -> Bool { Cleaner.isRunning(owners, among: running) }
    func isBusy(_ item: CacheItem) -> Bool { item.usedBy != nil || isOpen(item.owners) }

    /// Command-line tools come and go without notice, so look again whenever the user comes back.
    func refreshUsers() {
        guard phase == .ready, !caches.isEmpty else { return }
        let urls = caches.map(\.url)
        Task {
            let users = await Task.detached {
                let open = OpenFiles.now()
                return Dictionary(uniqueKeysWithValues: urls.map { ($0, open.user(of: $0)) })
            }.value
            for index in caches.indices { if let user = users[caches[index].url] { caches[index].usedBy = user } }
            refreshRunning()
        }
    }

    /// Asks the app to quit, the same way the Dock does, so it can still offer to save.
    func quit(_ owners: [String]) {
        guard !Demo.isOn else { return }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy != .prohibited {
            if let id = app.bundleIdentifier, Cleaner.isRunning(owners, among: [id]) { app.terminate() }
        }
    }

    // MARK: Scanning

    private func enter(_ phase: Phase) {
        withAnimation(.spring(duration: 0.45, bounce: 0.2)) {
            self.phase = phase
            phaseSince = Date()
        }
    }

    func rescan() {
        guard phase != .cleaning, phase != .undoing else { return }
        scan?.cancel()
        enter(.scanning)
        outcome = nil
        let (locations, policy, includeProtected) = (locations, policy, includeProtected)
        scan = Task {
            let started = Date()
            let scanner = await Task.detached { Self.scanner(locations: locations, policy: policy, includeProtected: includeProtected) }.value
            let show: @Sendable (String) -> Void = { name in Task { @MainActor in self.scanningName = name } }
            async let foundCaches = scanner.caches(progress: show)
            async let foundLeftovers = scanner.leftovers(progress: show)
            async let foundDocker = Self.checkDocker(installed: !Self.engines(among: scanner.matcher.apps, home: locations.home).isEmpty, home: locations.home)
            let (newCaches, newLeftovers, newDocker) = await (foundCaches, foundLeftovers, foundDocker)
            // A scan can be too quick to see; let the droid finish a look around.
            let left = 0.9 - Date().timeIntervalSince(started)
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            guard !Task.isCancelled else { return }
            caches = newCaches
            leftovers = newLeftovers
            docker = newDocker
            if docker == nil, page == .docker { page = .caches }
            apps = scanner.matcher.apps.filter { !$0.isApple && $0.bundleID != Bundle.main.bundleIdentifier }
            dropStalePicks()
            if let chosen = chosenApp, !apps.contains(chosen) { choose(nil) }
            enter(.ready)
            await measureApps(apps)
        }
    }

    // MARK: Docker

    var pages: [Page] { Page.allCases.filter { $0 != .docker || docker != nil } }

    nonisolated private static func engines(among apps: [InstalledApp], home: URL) -> [DockerCache.Engine] {
        DockerCache.Engine.installed(among: Set(apps.map(\.bundleID)), home: home)
    }

    /// The one whose build cache is shown, or would be if it were open.
    var engine: DockerCache.Engine {
        switch docker {
        case .ready(_, let engine), .failed(_, let engine): engine
        case .notRunning, nil: Self.engines(among: apps, home: locations.home).first ?? .docker
        }
    }

    /// The app to open for it. Colima doesn't have one.
    private var engineApp: InstalledApp? { apps.first { $0.bundleID == engine.bundleID } }
    var canOpenEngine: Bool { engineApp != nil }

    nonisolated private static func checkDocker(installed: Bool, home: URL) async -> DockerCache.State? {
        guard installed else { return nil }
        return await Task.detached { Demo.isOn ? Demo.dockerState : DockerCache(home: home).check() }.value
    }

    func refreshDocker() async {
        guard docker != nil, phase == .ready else { return }
        let state = await Self.checkDocker(installed: true, home: locations.home)
        if phase == .ready, state != docker { withAnimation(.snappy) { docker = state } }
    }

    /// Opens Docker and waits for its engine, which takes a while to start.
    func openDocker() {
        guard !Demo.isOn, !isOpeningDocker, let app = engineApp else { return }
        isOpeningDocker = true
        NSWorkspace.shared.openApplication(at: app.url, configuration: .init())
        Task {
            for _ in 0..<60 {
                try? await Task.sleep(for: .seconds(2))
                await refreshDocker()
                if docker != .notRunning { break }
            }
            isOpeningDocker = false
        }
    }

    /// Runs after the user confirms, because Docker deletes for good.
    func clearDocker() {
        guard page == .docker, canClean else { return }
        let home = locations.home, engine = engine
        flights = []
        gulp = .distantPast
        outcome = nil
        dockerAnswer = nil
        enter(.cleaning)
        Task {
            Task { dockerAnswer = await Task.detached { Demo.isOn ? Demo.clearDocker() : DockerCache(home: home).clear(in: engine) }.value }
            // Docker doesn't say how far along it is, so keep the boxes coming until it's done.
            var count = 0
            while dockerAnswer == nil || (count < 7 && !Self.reduceMotion) {
                if !Self.reduceMotion { launch(Job(request: .init(url: home, bytes: 0), symbol: "shippingbox.fill"), index: count) }
                count += 1
                try? await Task.sleep(for: .seconds(0.32))
            }
            if !Self.reduceMotion { try? await Task.sleep(for: .seconds(Flight.duration + 0.4)) }
            switch dockerAnswer {
            case .success(let bytes): outcome = Outcome(cleared: bytes)
            case .failure(let problem): outcome = Outcome(problem: problem.text)
            case nil: break
            }
            docker = await Self.checkDocker(installed: true, home: home)
            enter(.done)
        }
    }

    private func dropStalePicks() {
        pickedCaches.formIntersection(caches.map(\.url))
        pickedLeftovers.formIntersection(leftovers.flatMap(\.files).map(\.url))
        pickedRelated.formIntersection(related.map(\.file.url))
    }

    private func measureApps(_ apps: [InstalledApp]) async {
        for app in apps where appSizes[app.url] == nil {
            if Task.isCancelled { return }
            let url = app.url
            let bytes = await Task.detached(priority: .utility) { DiskUsage.measure(url).bytes }.value
            withAnimation(.snappy) { appSizes[url] = bytes }
        }
    }

    // MARK: Uninstalling

    func choose(_ app: InstalledApp?) {
        withAnimation(.snappy) {
            chosenApp = app
            related = []
            relatedKept = []
            hasOtherCopy = false
            pickedRelated = []
        }
        guard let app else { return }
        isFindingRelated = true
        let (locations, policy, includeProtected) = (locations, policy, includeProtected)
        Task {
            let (files, kept, otherCopy) = await Task.detached {
                let scanner = Self.scanner(locations: locations, policy: policy, includeProtected: includeProtected)
                return (await scanner.files(of: app), scanner.keptFiles(of: app), scanner.hasOtherCopy(of: app))
            }.value
            guard chosenApp == app else { return }
            withAnimation(.snappy) {
                related = files
                relatedKept = kept
                hasOtherCopy = otherCopy
                pickedRelated = Set(files.filter(\.startsTicked).map(\.file.url))
                isFindingRelated = false
            }
        }
    }

    /// An app dropped on the window.
    func drop(_ urls: [URL]) -> Bool {
        guard phase == .ready, let url = urls.first(where: { $0.pathExtension == "app" }),
              let app = apps.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) else { return false }
        page = .uninstall
        choose(app)
        return true
    }

    /// The Homebrew name of an app Homebrew installed. Homebrew keeps its own record of those.
    func homebrewName(of app: InstalledApp) -> String? {
        guard !Demo.isOn else { return nil }
        let files = FileManager.default
        let room = "/opt/homebrew/Caskroom"
        for cask in (try? files.contentsOfDirectory(atPath: room)) ?? [] {
            for version in (try? files.contentsOfDirectory(atPath: "\(room)/\(cask)")) ?? [] {
                // The Caskroom holds a link to the app; it need not resolve.
                if (try? files.contentsOfDirectory(atPath: "\(room)/\(cask)/\(version)"))?.contains(app.url.lastPathComponent) == true { return cask }
            }
        }
        return nil
    }

    // MARK: Selection

    struct Job {
        var request: Cleaner.Request
        var icon: NSImage?
        var symbol: String
    }

    private var jobs: [Job] {
        switch page {
        case .caches:
            return caches.filter { pickedCaches.contains($0.url) && !isBusy($0) }.map { item in
                Job(request: .init(url: item.url, bytes: item.usage.bytes, owners: item.owners), icon: item.app.map { Icons.icon(for: $0.url) },
                    symbol: item.kind == .log ? "doc.text" : "shippingbox")
            }
        case .leftovers:
            return leftovers.flatMap(\.files).filter { pickedLeftovers.contains($0.url) }.map { file in
                Job(request: .init(url: file.url, bytes: file.usage.bytes), symbol: file.place.symbol)
            }
        case .docker:
            return []
        case .uninstall:
            guard let app = chosenApp else { return [] }
            let owners = [app.bundleID]
            return [Job(request: .init(url: app.url, bytes: appSizes[app.url] ?? 0, owners: owners), icon: Icons.icon(for: app.url), symbol: "app")]
                + related.filter { pickedRelated.contains($0.file.url) }.map {
                    Job(request: .init(url: $0.file.url, bytes: $0.file.usage.bytes, owners: owners), symbol: $0.file.place.symbol)
                }
        }
    }

    var pickedCount: Int { jobs.count }
    var pickedBytes: Int64 { jobs.reduce(0) { $0 + $1.request.bytes } }
    var canClean: Bool {
        if page == .docker { return phase == .ready && dockerUnused > 0 }
        return phase == .ready && pickedCount > 0 && !(page == .uninstall && (isFindingRelated || isOpen([chosenApp?.bundleID ?? ""])))
    }

    var dockerUnused: Int64 { if case .ready(let unused, _) = docker { unused } else { 0 } }

    // MARK: Cleaning

    func clean() {
        guard canClean else { return }
        if page == .docker {
            isConfirmingDocker = true
            return
        }
        let (jobs, cleaner, uninstalling) = (jobs, cleaner, page == .uninstall)
        swallowed = 0
        flights = []
        gulp = .distantPast
        outcome = nil
        enter(.cleaning)
        // Moving to the Trash is nearly instant. Space the items out enough to enjoy, a few seconds at most.
        let gap = Self.reduceMotion ? 0 : min(0.34, max(0.05, 3.2 / Double(jobs.count)))
        Task {
            var result = Outcome()
            if gap > 0 { try? await Task.sleep(for: .seconds(0.45)) }
            for (index, job) in jobs.enumerated() {
                switch await Task.detached(operation: { cleaner.clean(job.request) }).value {
                case .success(let moved):
                    result.moved.append(moved)
                    launch(job, index: index)
                case .failure(let failure):
                    result.failed.append(failure)
                    // If the app itself won't go, its files must stay with it.
                    if uninstalling, index == 0 {
                        await finish(result)
                        return
                    }
                }
                if gap > 0 { try? await Task.sleep(for: .seconds(gap)) }
            }
            await finish(result)
        }
    }

    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Sends one item flying. The counter goes up when it lands.
    private func launch(_ job: Job, index: Int) {
        guard !Self.reduceMotion else {
            swallowed += job.request.bytes
            return
        }
        let flight = Flight(icon: job.icon, symbol: job.symbol, seed: Double(index))
        flights.append(flight)
        Task {
            try? await Task.sleep(for: .seconds(Flight.duration))
            flights.removeAll { $0.id == flight.id }
            gulp = Date()
            withAnimation(.snappy(duration: 0.25)) { swallowed += job.request.bytes }
        }
    }

    private func finish(_ result: Outcome) async {
        if !result.moved.isEmpty, !Self.reduceMotion { try? await Task.sleep(for: .seconds(Flight.duration + 0.4)) }
        outcome = result
        let gone = Set(result.moved.map(\.original))
        caches.removeAll { gone.contains($0.url) }
        for index in leftovers.indices { leftovers[index].files.removeAll { gone.contains($0.url) } }
        leftovers.removeAll { $0.files.isEmpty }
        apps.removeAll { gone.contains($0.url) }
        for url in gone { appSizes[url] = nil }
        related.removeAll { gone.contains($0.file.url) }
        if let chosen = chosenApp, gone.contains(chosen.url) { choose(nil) }
        dropStalePicks()
        enter(.done)
    }

    func undo() {
        guard phase == .done, let moved = outcome?.moved, !moved.isEmpty else { return }
        let cleaner = cleaner
        enter(.undoing)
        Task {
            if !Self.reduceMotion {
                for index in moved.indices.prefix(14) {
                    flights.append(Flight(symbol: "doc", seed: Double(index), outward: true))
                    gulp = Date()
                    try? await Task.sleep(for: .seconds(0.09))
                }
            }
            let failed = await Task.detached { cleaner.undo(moved) }.value
            if !Self.reduceMotion { try? await Task.sleep(for: .seconds(Flight.duration)) }
            flights = []
            if failed.isEmpty {
                enter(.ready)
                rescan()
            } else {
                outcome = Outcome(failed: failed)
                enter(.done)
            }
        }
    }

    /// Moving files, still offering Undo, or asking something: not a moment to quit for an update.
    var isOccupied: Bool { [.cleaning, .undoing, .done].contains(phase) || isConfirmingDocker }

    func dismissOutcome() {
        outcome = nil
        enter(.ready)
    }

    func openTrash() {
        if let trash = try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false) {
            NSWorkspace.shared.open(trash)
        }
    }

    // MARK: Permissions

    /// Whether Full Disk Access is on. Only this file's readability tells; its contents are never read.
    var hasFullDiskAccess: Bool {
        let descriptor = open(locations.library.appendingPathComponent("Application Support/com.apple.TCC/TCC.db").path, O_RDONLY)
        if descriptor >= 0 { close(descriptor) }
        return descriptor >= 0
    }

    func openPrivacySettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }
}

@MainActor
enum Icons {
    private static var cache: [URL: NSImage] = [:]
    static func icon(for url: URL) -> NSImage {
        if let icon = cache[url] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: Demo.isOn ? Demo.original(of: url).path : url.path)
        cache[url] = icon
        return icon
    }
}

extension Place {
    var symbol: String {
        switch self {
        case .support, .containers, .groupContainers: "folder"
        case .caches: "shippingbox"
        case .preferences, .preferencesByHost: "gearshape"
        case .httpStorages, .webKit: "globe"
        case .savedState: "macwindow"
        case .logs: "doc.text"
        case .launchAgents: "power"
        case .scripts: "applescript"
        }
    }
}

extension Int64 {
    var fileSize: String { formatted(.byteCount(style: .file, spellsOutZero: false)) }
}
