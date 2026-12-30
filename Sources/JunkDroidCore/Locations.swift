import Foundation

/// Where JunkDroid looks. Tests point `home` and `applicationFolders` at a temporary folder.
public struct Locations: Sendable {
    public var home: URL
    public var applicationFolders: [URL]

    public init(home: URL, applicationFolders: [URL]) {
        self.home = home
        self.applicationFolders = applicationFolders
    }

    public static var live: Locations {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return Locations(home: home, applicationFolders: [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
        ])
    }

    public var library: URL { home.appendingPathComponent("Library", isDirectory: true) }

    public func folder(_ place: Place) -> URL {
        library.appendingPathComponent(place.path, isDirectory: true)
    }
}

/// The per-app folders in ~/Library.
public enum Place: String, CaseIterable, Sendable {
    case support, caches, preferences, preferencesByHost, httpStorages, webKit, savedState, logs
    case launchAgents, scripts, containers, groupContainers

    var path: String {
        switch self {
        case .support: "Application Support"
        case .caches: "Caches"
        case .preferences: "Preferences"
        case .preferencesByHost: "Preferences/ByHost"
        case .httpStorages: "HTTPStorages"
        case .webKit: "WebKit"
        case .savedState: "Saved Application State"
        case .logs: "Logs"
        case .launchAgents: "LaunchAgents"
        case .scripts: "Application Scripts"
        case .containers: "Containers"
        case .groupContainers: "Group Containers"
        }
    }

    public var label: String {
        switch self {
        case .support: "Settings and data"
        case .caches: "Cache"
        case .preferences, .preferencesByHost: "Preferences"
        case .httpStorages, .webKit: "Web data"
        case .savedState: "Window state"
        case .logs: "Logs"
        case .launchAgents: "Starts at login"
        case .scripts: "Scripts"
        case .containers: "App data"
        case .groupContainers: "Shared app data"
        }
    }

    /// Reading these needs Full Disk Access, so they are only scanned when the user turns that on.
    public var isProtected: Bool { self == .containers || self == .groupContainers }

    /// Where apps keep what people made or set up in them. Whether that matters can't be told from
    /// outside, so JunkDroid never picks these by itself. WebKit counts: web-based apps save documents there.
    public var holdsData: Bool {
        switch self {
        case .support, .webKit, .containers, .groupContainers: true
        default: false
        }
    }

    /// Folders whose entries are named by bundle ID. Plain names there are not worth guessing about.
    var isKeyedByID: Bool {
        switch self {
        case .support, .caches, .logs: false
        default: true
        }
    }
}

extension URL {
    /// The path with symlinks in every folder above the item resolved, but not the item itself.
    var realPath: String {
        let parent = deletingLastPathComponent().path
        guard let resolved = realpath(parent, nil) else { return standardizedFileURL.path }
        defer { free(resolved) }
        let base = String(cString: resolved)
        return (base == "/" ? "" : base) + "/" + lastPathComponent
    }

    var fullyResolvedPath: String {
        guard let resolved = realpath(path, nil) else { return realPath }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

func children(of folder: URL) -> [URL] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    return names.sorted().filter { $0 != ".DS_Store" && $0 != ".localized" }.map { folder.appendingPathComponent($0) }
}
