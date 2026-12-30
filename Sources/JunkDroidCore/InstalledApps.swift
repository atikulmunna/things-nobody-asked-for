import Foundation
import Security

public struct InstalledApp: Identifiable, Hashable, Sendable {
    public var url: URL
    public var bundleID: String
    public var name: String
    public var executable: URL?
    /// Bundle IDs of the extensions, helpers and login items inside the app.
    public var embeddedIDs: Set<String> = []
    public var teamID: String?
    public var groups: Set<String> = []

    public var id: URL { url }
    public var isApple: Bool { bundleID.lowercased().hasPrefix("com.apple.") }
    var allIDs: Set<String> { embeddedIDs.union([bundleID]) }

    public init(url: URL, bundleID: String, name: String, executable: URL? = nil, embeddedIDs: Set<String> = [],
                teamID: String? = nil, groups: Set<String> = []) {
        self.url = url
        self.bundleID = bundleID
        self.name = name
        self.executable = executable
        self.embeddedIDs = embeddedIDs
        self.teamID = teamID
        self.groups = groups
    }

    /// Reads an app bundle; nil if it isn't one.
    public init?(at url: URL) {
        var bundle = url
        var info = Self.info(of: url)
        if info == nil {
            // iPhone and iPad apps keep the real bundle in Wrapper/.
            guard let inner = children(of: url.appendingPathComponent("Wrapper")).first(where: { $0.pathExtension == "app" }),
                  let plist = NSDictionary(contentsOf: inner.appendingPathComponent("Info.plist")) as? [String: Any]
            else { return nil }
            bundle = inner
            info = plist
        }
        guard let info, let bundleID = info["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { return nil }
        self.init(url: url, bundleID: bundleID, name: url.deletingPathExtension().lastPathComponent)
        if let executable = info["CFBundleExecutable"] as? String {
            self.executable = bundle.appendingPathComponent("Contents/MacOS/\(executable)")
        }
        let nested = ["PlugIns", "Extensions", "XPCServices", "Library/LoginItems", "Library/SystemExtensions",
                      "Helpers", "Frameworks", "MacOS", "Resources"]
        for folder in nested {
            for item in children(of: url.appendingPathComponent("Contents/\(folder)"))
            where ["app", "appex", "xpc", "systemextension"].contains(item.pathExtension) {
                // Frameworks many apps carry, such as Sparkle's updater, don't identify any one of them.
                if let id = Self.info(of: item)?["CFBundleIdentifier"] as? String, !Knowledge.isSharedID(id) { embeddedIDs.insert(id) }
            }
        }
        readSignature(of: url)
    }

    private static func info(of bundle: URL) -> [String: Any]? {
        NSDictionary(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
    }

    private mutating func readSignature(of url: URL) {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return }
        var details: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &details) == errSecSuccess,
              let details = details as? [String: Any] else { return }
        teamID = details[kSecCodeInfoTeamIdentifier as String] as? String
        let entitlements = details[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        groups = Set(entitlements?["com.apple.security.application-groups"] as? [String] ?? [])
    }

    /// Bundle IDs of software that isn't an app: plug-ins, input methods, settings panes, helpers and
    /// background services. Files with these IDs have an owner even though no app does.
    public static func otherIDs(library: URL) -> Set<String> {
        var ids = Set<String>()
        for base in [library, URL(fileURLWithPath: "/Library", isDirectory: true)] {
            for folder in ["Input Methods", "PreferencePanes", "Screen Savers", "Services", "QuickLook", "Internet Plug-Ins", "Extensions",
                           "Spotlight", "Audio/Plug-Ins/Components", "Audio/Plug-Ins/VST", "Audio/Plug-Ins/VST3", "Audio/Plug-Ins/HAL",
                           "Audio/Plug-Ins/CLAP", "CoreMediaIO/Plug-Ins/DAL"] {
                for item in children(of: base.appendingPathComponent(folder)) {
                    if let id = info(of: item)?["CFBundleIdentifier"] as? String { ids.insert(id) }
                }
            }
        }
        for folder in ["/Library/LaunchDaemons", "/Library/LaunchAgents", "/Library/PrivilegedHelperTools"] {
            for item in children(of: URL(fileURLWithPath: folder)) { ids.insert(OwnerMatcher.strippingSuffixes(item.lastPathComponent)) }
        }
        return ids.filter { !Knowledge.isSystem($0) }
    }

    /// Every app in `folders`, and one folder further down (Utilities, Setapp and the like).
    public static func all(in folders: [URL]) -> [InstalledApp] {
        var bundles: [URL] = []
        for folder in folders {
            for item in children(of: folder) {
                if item.pathExtension == "app" {
                    bundles.append(item)
                } else if item.hasDirectoryPath || (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    bundles += children(of: item).filter { $0.pathExtension == "app" }
                }
            }
        }
        return bundles.compactMap(InstalledApp.init(at:))
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
