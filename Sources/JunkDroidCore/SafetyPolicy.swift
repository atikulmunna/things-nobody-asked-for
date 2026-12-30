import Foundation

/// The last word on what may be moved to the Trash. Scanning decides what to show; this is checked
/// again right before anything moves, so a mistake in the scan can't reach other files.
public struct SafetyPolicy: Sendable {
    public var locations: Locations
    /// Never touched, nor anything inside them or any folder around them.
    public var keep: [URL]
    /// JunkDroid itself.
    var ownBundle: URL?

    public init(locations: Locations, keep: [URL], ownBundle: URL? = nil) {
        self.locations = locations
        self.keep = keep
        self.ownBundle = ownBundle
    }

    /// Things that take long to get back: AI models, the Android emulator, and Docker's images.
    public static func defaultKeep(home: URL) -> [URL] {
        [".cache/huggingface", ".android", "Library/Containers/com.docker.docker", "Library/Group Containers/group.com.docker"]
            .map { home.appendingPathComponent($0) }
    }

    /// Why `url` must stay, or nil if it may go to the Trash.
    public func refusal(for url: URL) -> String? {
        let name = url.lastPathComponent
        guard url.isFileURL, url.path.hasPrefix("/"), !url.pathComponents.contains(".."), !name.isEmpty, name != "/" else {
            return "Not a valid path"
        }
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return "It no longer exists" }
        if info.st_mode & S_IFMT == S_IFLNK { return "It's a link to something else" }
        guard let kind = allowedKind(of: url) else { return "It's outside the folders JunkDroid cleans" }

        switch kind {
        case .app:
            guard name.hasSuffix(".app") else { return "It isn't an app" }
            if let ownBundle, ownBundle.fullyResolvedPath == url.fullyResolvedPath { return "It's JunkDroid itself" }
            let id = (NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))?["CFBundleIdentifier"] as? String) ?? ""
            if Knowledge.isSystem(id) { return "It's an Apple app" }
        case .library:
            // Hidden files here are macOS's, such as .GlobalPreferences.plist (every app's shared settings).
            if name.hasPrefix(".") || Knowledge.isSystem(OwnerMatcher.strippingSuffixes(name)) { return "It belongs to macOS" }
            if Knowledge.vendorFolders[name] != nil || name == "Microsoft", url.deletingLastPathComponent().lastPathComponent == "Application Support" {
                return "Several apps share it"
            }
            if PersonalData.isPrecious(name) { return Self.preciousReason }
        case .cache:
            if PersonalData.isPrecious(name) { return Self.preciousReason }
        }
        if name == ".venv" || name == "venv" || access(url.appendingPathComponent("pyvenv.cfg").path, F_OK) == 0 {
            return "It's a Python environment"
        }
        return keepRefusal(for: url)
    }

    static let preciousReason = "It can hold things you can't get back"

    /// Set when the keep list covers `url`.
    public func keepRefusal(for url: URL) -> String? {
        let path = url.realPath.lowercased()
        for kept in keep.map({ $0.realPath.lowercased() }) {
            if path == kept || path.hasPrefix(kept + "/") { return "It's on your keep list" }
            if kept.hasPrefix(path + "/"), access(kept, F_OK) == 0 { return "Something on your keep list is inside it" }
        }
        return nil
    }

    private enum Kind { case app, library, cache }

    /// Only direct children of known folders qualify, compared after resolving links.
    private func allowedKind(of url: URL) -> Kind? {
        let parent = url.deletingLastPathComponent().fullyResolvedPath
        func matches(_ folder: URL) -> Bool { folder.fullyResolvedPath == parent }

        if Place.allCases.contains(where: { matches(locations.folder($0)) }) {
            return url.lastPathComponent == "ByHost" ? nil : .library
        }
        for vendor in Knowledge.vendorFolders.keys
        where matches(locations.folder(.support).appendingPathComponent(vendor)) || matches(locations.folder(.caches).appendingPathComponent(vendor)) {
            return .library
        }
        if matches(locations.home.appendingPathComponent(".cache")) { return .cache }
        if matches(locations.home.appendingPathComponent(".npm")) { return ["_cacache", "_npx", "_logs"].contains(url.lastPathComponent) ? .cache : nil }
        if matches(locations.library.appendingPathComponent("Developer/Xcode")) { return url.lastPathComponent == "DerivedData" ? .cache : nil }
        for folder in locations.applicationFolders where matches(folder) { return .app }
        // One folder further down, like Setapp. Utilities belongs to macOS.
        for folder in locations.applicationFolders
        where url.deletingLastPathComponent().deletingLastPathComponent().fullyResolvedPath == folder.fullyResolvedPath {
            return .app
        }
        return nil
    }
}
