import Foundation

/// Who a file in ~/Library belongs to.
public enum Owner: Equatable, Sendable {
    /// Part of macOS.
    case system
    /// An installed app. `exact` is false when only the name matched.
    case installed(InstalledApp, exact: Bool)
    /// The app isn't in an Applications folder, but it exists somewhere else.
    case elsewhere(URL)
    /// Something else still relies on it, or no single app owns it.
    case shared(String)
    /// It has an app's bundle ID or known folder name, and that app isn't installed.
    case gone(name: String, id: String?)
    /// A plain name nothing recognises.
    case unknown(name: String)
}

public struct OwnerMatcher: Sendable {
    public var apps: [InstalledApp]
    /// Bundle IDs of plug-ins, helpers and other software that isn't an app.
    var otherIDs: Set<String>
    /// Finds an app by bundle ID anywhere on this Mac (Launch Services).
    var locate: @Sendable (String) -> URL?
    /// Whether a command-line tool by this name is installed.
    var hasTool: @Sendable (String) -> Bool
    /// The installed app whose program mentions this name, for folders kept under an older name.
    var mentioned: @Sendable (String) -> InstalledApp?
    /// Answers so far. Some take a search through every app's program.
    private let known = Mutex<[String: Owner]>([:])

    public init(apps: [InstalledApp], otherIDs: Set<String> = [], locate: @escaping @Sendable (String) -> URL? = { _ in nil },
                hasTool: @escaping @Sendable (String) -> Bool = { _ in false },
                mentioned: (@Sendable (String) -> InstalledApp?)? = nil) {
        self.apps = apps
        self.otherIDs = otherIDs
        self.locate = locate
        self.hasTool = hasTool
        self.mentioned = mentioned ?? { Self.search(apps, for: $0) }
    }

    public func owner(of entry: String, keyedByID: Bool) -> Owner {
        let key = (keyedByID ? "id:" : "name:") + entry
        if let owner = known.withLock({ $0[key] }) { return owner }
        let owner = findOwner(of: entry, keyedByID: keyedByID)
        known.withLock { $0[key] = owner }
        return owner
    }

    private func findOwner(of entry: String, keyedByID: Bool) -> Owner {
        var name = Self.strippingSuffixes(entry)
        if Knowledge.isSystem(name) { return .system }
        if UUID(uuidString: name) != nil { return .shared("No name to go by") }

        // Shared containers start with the developer's team ID.
        if let match = name.wholeMatch(of: #/([A-Z0-9]{10})\.(.+)/#) {
            let team = String(match.1)
            name = String(match.2)
            if Knowledge.isSystem(name) { return .system }
            if let owner = ownerOfGroup(entry) { return owner }
            if let app = apps.first(where: { $0.teamID == team }), installedApp(forID: name) == nil {
                return .shared("Same developer as \(app.name)")
            }
        }
        if name.hasPrefix("group.") {
            if let owner = ownerOfGroup(name) { return owner }
            name = String(name.dropFirst("group.".count))
        }

        if let known = Knowledge.byFolder[name.lowercased()] {
            if let app = installedApp(for: known) { return .installed(app, exact: true) }
            if let url = known.ids.lazy.compactMap(locate).first { return .elsewhere(url) }
            return .gone(name: known.name, id: known.ids.first)
        }
        return Self.looksLikeID(name) || Knowledge.app(forID: name) != nil || (keyedByID && name.contains(".") && !name.contains(" "))
            ? ownerOfID(name) : ownerOfPlainName(name)
    }

    /// A group container several apps use belongs to none of them alone.
    private func ownerOfGroup(_ group: String) -> Owner? {
        let users = apps.filter { $0.groups.contains(group) }
        guard let first = users.first else { return nil }
        return users.count == 1 ? .installed(first, exact: true) : .shared("Shared by \(first.name) and \(users[1].name)")
    }

    private func ownerOfID(_ entry: String) -> Owner {
        // JetBrains leaves the "com." off in some places.
        let id = entry.lowercased().hasPrefix("jetbrains.") ? "com." + entry : entry
        if let known = Knowledge.app(forID: id), installedApp(forID: id)?.exactly != true {
            if let app = installedApp(for: known) { return .installed(app, exact: true) }
            if let url = known.ids.lazy.compactMap(locate).first { return .elsewhere(url) }
            return .gone(name: known.name, id: known.ids.first)
        }
        if let match = installedApp(forID: id) { return .installed(match.app, exact: true) }
        if Knowledge.isSharedID(id) { return .shared("Used by developer tools") }
        if let url = locate(id) { return .elsewhere(url) }
        let vendor = Self.vendor(of: id)
        if let app = apps.first(where: { app in app.allIDs.contains { Self.vendor(of: $0) == vendor } }) {
            return .shared("Same developer as \(app.name)")
        }
        if otherIDs.contains(where: { Self.vendor(of: $0) == vendor }) { return .shared("Same developer as other installed software") }
        // Older bundle IDs and test builds: "dev.local.GlassLink", "local.easymd.test".
        for part in id.split(separator: ".").map(String.init) {
            if let app = appNamed(like: part) { return .installed(app, exact: false) }
        }
        if let app = mentioned(id) { return .shared("\(app.name) still uses this name") }
        return .gone(name: Self.displayName(forID: id), id: id)
    }

    private func ownerOfPlainName(_ name: String) -> Owner {
        if let app = appNamed(like: name) { return .installed(app, exact: Self.normalized(name) == Self.normalized(app.name)) }
        if Knowledge.sharedNames.contains(name.lowercased()) || hasTool(name) { return .shared("Used by command-line tools") }
        if Knowledge.macOSShips(name) { return .system }
        if name.count >= 6, let app = mentioned(name) { return .shared("\(app.name) still uses this name") }
        return .unknown(name: name)
    }

    // MARK: Matching

    /// The app a bundle ID belongs to: the same ID, or one inside the other ("com.brave.Browser.origin").
    private func installedApp(forID id: String) -> (app: InstalledApp, exactly: Bool)? {
        let id = id.lowercased()
        var best: (app: InstalledApp, length: Int)?
        for app in apps {
            for candidate in app.allIDs.map({ $0.lowercased() }) {
                if candidate == id { return (app, true) }
                let inside = id.hasPrefix(candidate + ".")
                let around = candidate.hasPrefix(id + ".") && id.split(separator: ".").count > 2
                if inside || around, candidate.count > best?.length ?? 0 { best = (app, candidate.count) }
            }
        }
        return best.map { ($0.app, false) }
    }

    private func installedApp(for known: Knowledge.KnownApp) -> InstalledApp? {
        let ids = known.ids.map { $0.lowercased() }
        return apps.first { app in
            // Stable and beta builds have separate data, so "com.google.Chrome.beta" isn't "com.google.Chrome".
            let id = app.bundleID.lowercased()
            return ids.contains { $0 == id || ($0.split(separator: ".").count == 2 && id.hasPrefix($0 + ".")) }
        }
    }

    /// An app by exactly this ID, without counting relatives.
    func hasApp(withID id: String) -> Bool {
        apps.contains { $0.bundleID.caseInsensitiveCompare(id) == .orderedSame } || locate(id) != nil
    }

    private func appNamed(like name: String) -> InstalledApp? {
        let wanted = Self.normalized(name)
        guard wanted.count >= 3 else { return nil }
        let firstWord = Self.words(name).first ?? ""
        return apps.first { app in
            let product = Self.displayName(forID: app.bundleID)
            let names = [app.name, product, app.executable?.lastPathComponent ?? ""].map(Self.normalized)
            if names.contains(wanted) { return true }
            if names.contains(where: { $0.count >= 5 && !Knowledge.genericWords.contains($0) && wanted.contains($0) }) { return true }
            guard firstWord.count >= 4, !Knowledge.genericWords.contains(firstWord) else { return false }
            return [Self.words(app.name).first, Self.words(product).first].contains(firstWord)
        }
    }

    /// Looks for `name` inside the apps' programs. Skips very large ones, which would take too long.
    private static func search(_ apps: [InstalledApp], for name: String) -> InstalledApp? {
        let needle = Data(name.utf8)
        return apps.first { app in
            guard !app.isApple, let executable = app.executable,
                  let size = try? executable.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 64 << 20,
                  let program = try? Data(contentsOf: executable, options: .mappedIfSafe) else { return false }
            return program.range(of: needle) != nil
        }
    }

    // MARK: Names

    static func strippingSuffixes(_ entry: String) -> String {
        var name = entry
        for suffix in [".plist", ".savedState", ".binarycookies", ".xml", ".log"] where name.hasSuffix(suffix) {
            name.removeLast(suffix.count)
        }
        // Per-Mac preferences end in the Mac's UUID.
        if let dot = name.lastIndex(of: "."), UUID(uuidString: String(name[name.index(after: dot)...])) != nil {
            name = String(name[..<dot])
        }
        return name
    }

    static func looksLikeID(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty }), !name.contains("/") else { return false }
        let domains: Set<String> = ["com", "org", "net", "io", "app", "dev", "me", "co", "ch", "de", "fr", "uk", "us", "ai", "md",
                                    "fyi", "ru", "jp", "cn", "nl", "se", "eu", "tv", "xyz", "local", "company"]
        return parts.count >= 3 && domains.contains(parts[0].lowercased())
    }

    static func vendor(of id: String) -> String {
        let parts = id.lowercased().split(separator: ".")
        let two = parts.prefix(2).joined(separator: ".")
        let isHosting = Knowledge.hostingPrefixes.contains(two) || Knowledge.hostingPrefixes.contains(String(parts.first ?? ""))
        return isHosting ? parts.prefix(3).joined(separator: ".") : two
    }

    static func displayName(forID id: String) -> String {
        var parts = id.split(separator: ".").map(String.init)
        while parts.count > 2, let last = parts.last, Knowledge.genericTails.contains(last.lowercased()) { parts.removeLast() }
        return parts.last ?? id
    }

    static func normalized(_ name: String) -> String {
        String(name.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }

    static func words(_ name: String) -> [String] {
        name.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
}
