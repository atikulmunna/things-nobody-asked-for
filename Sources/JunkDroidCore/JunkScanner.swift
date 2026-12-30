import Foundation

public struct CacheItem: Identifiable, Sendable {
    public enum Kind: Sendable { case rebuilds, slow, log }
    public var url: URL
    public var name: String
    public var detail: String
    public var kind: Kind
    public var usage: DiskUsage
    /// Bundle IDs of the app using it, which must not be running when it's cleaned.
    public var owners: [String]
    public var app: InstalledApp?
    /// A running program that has it open, such as a command-line tool.
    public var usedBy: String?
    public var id: URL { url }
}

public struct FoundFile: Identifiable, Sendable {
    public var url: URL
    public var place: Place
    public var usage: DiskUsage
    public var id: URL { url }
}

/// Everything one missing app seems to have left behind.
public struct Leftover: Identifiable, Sendable {
    public enum Confidence: Sendable { case likely, unsure }
    public var id: String
    public var name: String
    public var confidence: Confidence
    public var reason: String
    public var files: [FoundFile]
    public var bytes: Int64 { files.reduce(0) { $0 + $1.usage.bytes } }
    public var hasUnreadable: Bool { files.contains { $0.usage.unreadable } }
}

public struct RelatedFile: Identifiable, Sendable {
    public var file: FoundFile
    /// Matched by bundle ID or a known folder name. Otherwise only the name matched.
    public var exact: Bool
    public var id: URL { file.url }
    /// Whether it's ticked before the user has chosen anything: only what is surely this app's and
    /// surely replaceable. Not being able to look inside means it isn't.
    public var startsTicked: Bool { exact && !file.place.holdsData && file.usage.personal == nil && !file.usage.unreadable }
}

public struct JunkScanner: Sendable {
    public var locations: Locations
    public var matcher: OwnerMatcher
    public var policy: SafetyPolicy
    public var includeProtected: Bool
    var openFiles: OpenFiles
    /// Files changed more recently than this may still be in use.
    var recent: TimeInterval = 14 * 24 * 3600
    var now: @Sendable () -> Date = { Date() }

    public init(locations: Locations, matcher: OwnerMatcher, policy: SafetyPolicy, includeProtected: Bool = false,
                openFiles: OpenFiles = .none) {
        self.locations = locations
        self.matcher = matcher
        self.policy = policy
        self.includeProtected = includeProtected
        self.openFiles = openFiles
    }

    fileprivate var places: [Place] { Place.allCases.filter { includeProtected || !$0.isProtected } }

    // MARK: Caches

    /// Caches and logs of at least `minimum` bytes, biggest first.
    public func caches(minimum: Int64 = 1 << 20, progress: @escaping @Sendable (String) -> Void = { _ in }) async -> [CacheItem] {
        var candidates: [(URL, Bool)] = children(of: locations.folder(.caches)).map { ($0, false) }
        candidates += children(of: locations.home.appendingPathComponent(".cache")).map { ($0, false) }
        candidates += ["_cacache", "_npx"].map { (locations.home.appendingPathComponent(".npm/\($0)"), false) }
        candidates.append((locations.library.appendingPathComponent("Developer/Xcode/DerivedData"), false))
        candidates += children(of: locations.folder(.logs)).map { ($0, true) }

        return await concurrentMap(candidates) { url, isLog in
            guard policy.refusal(for: url) == nil else { return nil }
            progress(url.lastPathComponent)
            let isTools = Knowledge.toolCaches.contains(url.lastPathComponent.lowercased()) || Knowledge.slowCaches[url.lastPathComponent.lowercased()] != nil
            let usage = DiskUsage.measure(url, lookingFor: isTools ? .nothing : .cache)
            // Not everything apps put in a cache folder is a cache. JetBrains apps keep Local History there,
            // and Poetry keeps projects' Python environments there.
            guard usage.bytes >= minimum, usage.personal == nil, !usage.unreadable else { return nil }
            var item = cacheItem(url, isLog: isLog, usage: usage)
            item.usedBy = openFiles.user(of: url)
            return item
        }
        .sorted { $0.usage.bytes > $1.usage.bytes }
    }

    private func cacheItem(_ url: URL, isLog: Bool, usage: DiskUsage) -> CacheItem {
        let entry = url.lastPathComponent
        let key = entry.lowercased()
        let owner = matcher.owner(of: entry, keyedByID: false)
        var name = Knowledge.displayNames[key] ?? entry
        var owners: [String] = []
        var app: InstalledApp?
        if case .installed(let match, _) = owner {
            app = match
            name = match.name
            owners = [match.bundleID]
        } else if case .gone(let gone, let id) = owner {
            name = gone
            owners = id.map { [$0] } ?? []
        }
        if let vendor = Knowledge.vendorFolders[entry] {
            // One folder for all of a vendor's apps: none of them may be running.
            owners = vendor.map(\.id)
        }
        let kind: CacheItem.Kind = isLog ? .log : Knowledge.slowCaches[key] != nil ? .slow : .rebuilds
        let detail = Knowledge.slowCaches[key] ?? Knowledge.cacheNotes[key] ?? (name == entry ? (isLog ? "Logs" : "Cache") : entry)
        return CacheItem(url: url, name: name, detail: detail, kind: kind, usage: usage, owners: owners, app: app)
    }

    // MARK: Leftovers

    private struct Finding {
        var key: String
        var name: String
        var confidence: Leftover.Confidence
        var reason: String
        var file: FoundFile
    }

    public func leftovers(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> [Leftover] {
        var candidates: [(URL, Place)] = []
        for place in places { candidates += children(of: locations.folder(place)).map { ($0, place) } }

        // Names an installed app still uses somewhere, so a match elsewhere isn't a clean leftover.
        let inUse = Mutex<[String: String]>([:])
        var findings = await concurrentMap(candidates) { url, place -> Finding? in
            guard policy.refusal(for: url) == nil else { return nil }
            progress(url.lastPathComponent)
            if place == .launchAgents { return launchAgent(url) }
            // If something has it open, it wasn't left behind.
            if let user = openFiles.user(of: url) {
                inUse.withLock { $0[OwnerMatcher.normalized(OwnerMatcher.strippingSuffixes(url.lastPathComponent))] = user }
                return nil
            }
            let entry = url.lastPathComponent
            let key: String, name: String, reason: String
            var confidence = Leftover.Confidence.likely
            switch matcher.owner(of: entry, keyedByID: place.isKeyedByID) {
            case .system, .elsewhere: return nil
            case .installed(let app, _):
                inUse.withLock { $0[OwnerMatcher.normalized(OwnerMatcher.strippingSuffixes(entry))] = app.name }
                return nil
            case .shared(let why):
                inUse.withLock { $0[OwnerMatcher.normalized(OwnerMatcher.strippingSuffixes(entry))] = why }
                return nil
            case .gone(let app, _):
                (key, name, reason) = (OwnerMatcher.normalized(app), app, "\(app) isn't installed")
            case .unknown(let plain):
                // Only settings folders are worth asking about; plainly named caches are on the Caches page.
                guard place == .support else { return nil }
                (key, name, reason) = (OwnerMatcher.normalized(plain), plain, "No installed app has this name, but a tool might use it")
                confidence = .unsure
            }
            if place == .support, BrowserConnectors.areInUse(in: url) { return nil }
            let usage = DiskUsage.measure(url, lookingFor: .data)
            // Unknown and personal: no reason to bring it up at all.
            if confidence == .unsure, usage.personal != nil { return nil }
            return Finding(key: key, name: name, confidence: confidence, reason: reason, file: FoundFile(url: url, place: place, usage: usage))
        }
        findings += await vendorLeftovers()

        let used = inUse.withLock { $0 }
        return Dictionary(grouping: findings, by: \.key).compactMap { key, group in
            // macOS makes empty folders for apps by the dozen. Alone, they aren't worth anyone's attention.
            guard group.contains(where: { $0.file.usage.bytes > 0 || $0.file.usage.unreadable }) else { return nil }
            let best = group.first { $0.confidence == .likely } ?? group[0]
            var item = Leftover(id: key, name: best.name, confidence: best.confidence, reason: best.reason,
                                files: group.map(\.file).sorted { $0.usage.bytes > $1.usage.bytes })
            if item.confidence == .likely {
                if let personal = group.lazy.compactMap(\.file.usage.personal).first {
                    item.confidence = .unsure
                    item.reason += ", but this holds \(personal)"
                } else if used[key] != nil {
                    item.confidence = .unsure
                    item.reason += ", but something here still uses its name"
                } else if item.hasUnreadable {
                    item.confidence = .unsure
                    item.reason += ", but macOS won't let JunkDroid look inside"
                } else if let newest = group.compactMap(\.file.usage.newest).max(), now().timeIntervalSince(newest) < recent {
                    let days = Int(now().timeIntervalSince(newest) / 86400)
                    item.confidence = .unsure
                    item.reason += ", but its files changed " + (days < 1 ? "today" : days == 1 ? "yesterday" : "\(days) days ago")
                } else if group.contains(where: { $0.file.place.holdsData && $0.file.usage.bytes > 0 }) {
                    item.confidence = .unsure
                    item.reason += ", but its settings and data are here too"
                }
            }
            return item
        }
        .sorted { ($0.bytes, $1.name) > ($1.bytes, $0.name) }
    }

    /// Folders of missing apps inside a folder their vendor's other apps still use ("Google/Chrome").
    private func vendorLeftovers() async -> [Finding] {
        var candidates: [(URL, Place)] = []
        for vendor in Knowledge.vendorFolders.keys {
            for place in [Place.support, .caches] {
                candidates += children(of: locations.folder(place).appendingPathComponent(vendor)).map { ($0, place) }
            }
        }
        return await concurrentMap(candidates) { url, place in
            let vendor = url.deletingLastPathComponent().lastPathComponent
            guard let entry = Knowledge.vendorEntry(url.lastPathComponent, in: vendor), !matcher.hasApp(withID: entry.id),
                  policy.refusal(for: url) == nil, openFiles.user(of: url) == nil, !BrowserConnectors.areInUse(in: url) else { return nil }
            return Finding(key: OwnerMatcher.normalized(entry.name), name: entry.name, confidence: .likely,
                           reason: "\(entry.name) isn't installed",
                           file: FoundFile(url: url, place: place, usage: .measure(url, lookingFor: .data)))
        }
    }

    /// A login item whose program is gone.
    private func launchAgent(_ url: URL) -> Finding? {
        guard let plist = NSDictionary(contentsOf: url) as? [String: Any] else { return nil }
        let arguments = plist["ProgramArguments"] as? [String] ?? []
        guard let program = plist["Program"] as? String ?? arguments.first, program.hasPrefix("/") else { return nil }
        // "open -a /Applications/X.app" and "sh /path/script": what matters is the file they are given.
        let launchers: Set<String> = ["/usr/bin/open", "/bin/sh", "/bin/bash", "/bin/zsh", "/usr/bin/env"]
        let target = launchers.contains(program) ? arguments.dropFirst().first { $0.hasPrefix("/") } : program
        guard let target else { return nil }
        // Only "not found" counts. A folder we may not read, or a drive that isn't plugged in, doesn't.
        if target.hasPrefix("/Volumes/") { return nil }
        var info = stat()
        guard stat(target, &info) != 0, errno == ENOENT || errno == ENOTDIR else { return nil }
        let label = plist["Label"] as? String ?? OwnerMatcher.strippingSuffixes(url.lastPathComponent)
        let known = Knowledge.app(forID: label)?.name ?? OwnerMatcher.displayName(forID: label)
        return Finding(key: OwnerMatcher.normalized(known), name: known, confidence: .likely,
                       reason: "Starts a program that no longer exists",
                       file: FoundFile(url: url, place: .launchAgents, usage: .measure(url)))
    }

    // MARK: Uninstalling

    /// The files that belong to `app`, for removing it completely.
    public func files(of app: InstalledApp) async -> [RelatedFile] {
        // Two copies of an app share one set of files, which the other copy still needs.
        guard !hasOtherCopy(of: app) else { return [] }
        var candidates: [(URL, Place)] = []
        for place in places { candidates += children(of: locations.folder(place)).map { ($0, place) } }
        var related = await concurrentMap(candidates) { url, place -> RelatedFile? in
            guard case .installed(let owner, let exact) = matcher.owner(of: url.lastPathComponent, keyedByID: place.isKeyedByID),
                  owner.url == app.url, policy.refusal(for: url) == nil else { return nil }
            return RelatedFile(file: FoundFile(url: url, place: place, usage: .measure(url, lookingFor: .data)), exact: exact)
        }
        for vendor in Knowledge.vendorFolders.keys {
            for place in [Place.support, .caches] {
                for url in children(of: locations.folder(place).appendingPathComponent(vendor)) {
                    guard let entry = Knowledge.vendorEntry(url.lastPathComponent, in: vendor),
                          entry.id.caseInsensitiveCompare(app.bundleID) == .orderedSame, policy.refusal(for: url) == nil,
                          !related.contains(where: { $0.file.url == url.deletingLastPathComponent() }) else { continue }
                    related.append(RelatedFile(file: FoundFile(url: url, place: place, usage: .measure(url, lookingFor: .data)), exact: true))
                }
            }
        }
        return related.sorted { ($0.exact ? 1 : 0, $0.file.usage.bytes) > ($1.exact ? 1 : 0, $1.file.usage.bytes) }
    }
}

extension JunkScanner {
    public func hasOtherCopy(of app: InstalledApp) -> Bool {
        matcher.apps.contains { $0.url != app.url && $0.bundleID.caseInsensitiveCompare(app.bundleID) == .orderedSame }
            || matcher.locate(app.bundleID).map { $0.fullyResolvedPath != app.url.fullyResolvedPath } == true
    }

    /// Files of `app` that JunkDroid won't touch, because they can't be replaced.
    public func keptFiles(of app: InstalledApp) -> [URL] {
        places.flatMap { place in
            children(of: locations.folder(place)).filter { url in
                guard case .installed(let owner, _) = matcher.owner(of: url.lastPathComponent, keyedByID: place.isKeyedByID), owner.url == app.url else { return false }
                return policy.refusal(for: url) == SafetyPolicy.preciousReason || policy.keepRefusal(for: url) != nil
            }
        }
    }
}

/// Browser extensions talk to apps through small files that the apps put in every browser's settings
/// folder, even for browsers that were never installed. Claude Code, for one, makes "Vivaldi" and "Arc"
/// folders this way. A folder holding nothing else belongs to those apps, not to the browser.
enum BrowserConnectors {
    static func areInUse(in folder: URL) -> Bool {
        let folder = connectorsIfNothingElse(in: folder) ?? folder
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: []) else { return false }
        var hosts: [URL] = []
        for case let url as URL in walker {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true || url.lastPathComponent == ".DS_Store" { continue }
            guard url.deletingLastPathComponent().lastPathComponent == "NativeMessagingHosts", url.pathExtension == "json",
                  hosts.count < 100 else { return false }
            hosts.append(url)
        }
        return hosts.contains { url in
            guard let data = try? Data(contentsOf: url), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let program = json["path"] as? String else { return false }
            return access(program, F_OK) == 0
        }
    }

    /// macOS keeps other programs from listing a browser's folder, even when the browser was never
    /// installed. The number of things in it can still be read, and so can the connectors folder: if
    /// that's the only thing there, there's nothing else to know.
    private static func connectorsIfNothingElse(in folder: URL) -> URL? {
        guard (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) == nil else { return nil }
        let connectors = folder.appendingPathComponent("NativeMessagingHosts")
        var outer = stat(), inner = stat()
        guard lstat(folder.path, &outer) == 0, lstat(connectors.path, &inner) == 0,
              outer.st_mode & S_IFMT == S_IFDIR, inner.st_mode & S_IFMT == S_IFDIR else { return nil }
        // A folder's link count is what it holds, plus two.
        let others = access(folder.appendingPathComponent(".DS_Store").path, F_OK) == 0 ? 1 : 0
        return Int(outer.st_nlink) == 2 + 1 + others ? connectors : nil
    }
}

/// A value behind a lock.
final class Mutex<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()
    init(_ value: Value) { self.value = value }
    func withLock<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

/// Runs `transform` on a few items at a time, dropping nils.
func concurrentMap<Item: Sendable, Result: Sendable>(_ items: [Item], _ transform: @escaping @Sendable (Item) -> Result?) async -> [Result] {
    await withTaskGroup(of: Result?.self) { group in
        var waiting = items.makeIterator()
        for _ in 0..<6 {
            guard let item = waiting.next() else { break }
            group.addTask { transform(item) }
        }
        var results: [Result] = []
        while let result = await group.next() {
            if let result { results.append(result) }
            if !Task.isCancelled, let item = waiting.next() { group.addTask { transform(item) } }
        }
        return results
    }
}
