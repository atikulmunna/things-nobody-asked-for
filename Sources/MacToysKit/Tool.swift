import AppKit
import SwiftUI

/// One of macToys' utilities. The app starts and stops it, puts its actions in the menu bar menu
/// and its page in Settings.
@MainActor
public protocol Tool: AnyObject {
    /// Stable identifier: "clipboard", "notch", "pin", "terminal".
    var id: String { get }
    var name: String { get }
    /// One sentence for the overview.
    var summary: String { get }
    /// The main shortcut, shown in the overview, if the tool has one.
    var shortcut: String? { get }
    var isRunning: Bool { get }
    /// The app calls this to open the tool's page in Settings (e.g. from a "Settings…" item in the tool's own UI).
    var openSettings: (() -> Void)? { get set }

    func start()
    func stop()
    /// Adds the tool's actions to its submenu in the menu bar menu. Called each time the menu opens.
    func populateMenu(_ menu: NSMenu)
    /// The tool's page in Settings.
    func makeSettingsView() -> AnyView
    /// The app is quitting.
    func prepareForQuit()
}

public extension Tool {
    func prepareForQuit() {}
}

/// Each tool keeps its settings in its own defaults suite, so their keys never collide. The first
/// time, settings are copied over from the standalone app the tool used to be.
public enum ToolDefaults {
    public static func suite(_ toolID: String, importingFrom legacyDomain: String) -> UserDefaults {
        let name = "io.github.atikulmunna.mactoys.\(toolID)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        let marker = "macToys.importedLegacySettings"
        if !defaults.bool(forKey: marker) {
            if let legacy = UserDefaults.standard.persistentDomain(forName: legacyDomain) {
                // Window frames and status item positions belonged to the old app.
                for (key, value) in legacy where !key.hasPrefix("NS") {
                    defaults.set(value, forKey: key)
                }
                NSLog("macToys: imported \(legacy.count) settings for \(toolID) from \(legacyDomain)")
            }
            defaults.set(true, forKey: marker)
        }
        return defaults
    }
}

/// macToys' own folder in Application Support.
public enum ToolFiles {
    public static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("macToys", isDirectory: true)
    }

    /// A tool's data folder, copied the first time from where its standalone app kept it.
    public static func directory(_ name: String, importingFrom legacyName: String?) -> URL {
        let url = supportDirectory.appendingPathComponent(name, isDirectory: true)
        let manager = FileManager.default
        if !manager.fileExists(atPath: url.path), let legacyName {
            let legacy = url.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(legacyName, isDirectory: true)
            if manager.fileExists(atPath: legacy.path) {
                try? manager.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
                do {
                    try manager.copyItem(at: legacy, to: url)
                    NSLog("macToys: copied \(legacy.path) to \(url.path)")
                } catch {
                    NSLog("macToys: couldn't copy \(legacy.path): \(error.localizedDescription)")
                }
            }
        }
        return url
    }
}
