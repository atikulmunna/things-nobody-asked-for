import AppKit
import ClipboardTool
import MacToysKit
import NotchTool
import PinTool
import RingTool
import ServiceManagement
import TerminalTool

/// The tools, which of them are on, and the app-wide settings.
@MainActor
final class AppModel: ObservableObject {
    enum Page: Hashable {
        case general
        case tool(String)
    }

    let clipboard = ClipboardTool()
    let notch = NotchTool()
    let pin = PinTool()
    let ring = RingTool()
    let terminal = TerminalTool()
    /// In the order they're listed.
    var tools: [any Tool] { [clipboard, notch, pin, ring, terminal] }
    let updater = Updater()

    @Published var page: Page = .general
    /// Bumped when a tool starts or stops, so Settings redraws its page.
    @Published private(set) var revision = 0

    private let defaults = UserDefaults.standard

    var hasLaunchedBefore: Bool {
        get { defaults.bool(forKey: "hasLaunchedBefore") }
        set { defaults.set(newValue, forKey: "hasLaunchedBefore") }
    }

    func tool(_ id: String) -> (any Tool)? {
        tools.first { $0.id == id }
    }

    func isEnabled(_ tool: any Tool) -> Bool {
        defaults.object(forKey: "enabled.\(tool.id)") as? Bool ?? true
    }

    func setEnabled(_ tool: any Tool, _ enabled: Bool) {
        defaults.set(enabled, forKey: "enabled.\(tool.id)")
        enabled ? tool.start() : tool.stop()
        revision += 1
    }

    /// Starts the tools that are switched on. `MACTOYS_TOOLS=clipboard,pin` starts only those, for
    /// testing, without changing the saved choices.
    func startTools() {
        let only = Launch.onlyTools
        for tool in tools where only.map({ $0.contains(tool.id) }) ?? isEnabled(tool) {
            tool.start()
        }
        revision += 1
    }

    /// Loaded once: decoding the icon files on every redraw slowed page switches down.
    private var icons: [String: NSImage] = [:]

    func icon(for id: String) -> NSImage {
        if let icon = icons[id] { return icon }
        let icon: NSImage = Bundle.main.image(forResource: "tool-\(id)") ?? NSApp.applicationIconImage
        icons[id] = icon
        return icon
    }

    // MARK: Launch at login

    var launchesAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func setLaunchesAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("macToys: launch at login: \(error.localizedDescription)")
        }
        objectWillChange.send()
    }
}

/// Switches for testing:
///   MACTOYS_TOOLS=clipboard,notch,pin,ring,terminal   start only these tools (saved choices untouched)
///   MACTOYS_SETTINGS=general|clipboard|notch|pin|ring|terminal   open Settings on that page at launch
///   MACTOYS_APPEARANCE=light|dark
/// Each tool keeps its own switches from before: GLASSCLIP_*, GLASSNOTCH_*, GLASSPIN_*, GLASSRING_*, GLASSTERM_*.
enum Launch {
    private static let environment = ProcessInfo.processInfo.environment

    static var onlyTools: Set<String>? {
        environment["MACTOYS_TOOLS"].map { Set($0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }) }
    }
    static var settingsPage: String? { environment["MACTOYS_SETTINGS"] }
    /// MACTOYS_NAVIGATE=<tool>: with MACTOYS_SETTINGS, switch to that tool's page 2.5 s later.
    static var navigateTo: String? { environment["MACTOYS_NAVIGATE"] }
    /// MACTOYS_SCREENSHOT=1: with MACTOYS_SETTINGS, bring Settings to the front for screenshots.
    static var screenshotMode: Bool { environment["MACTOYS_SCREENSHOT"] != nil }
    /// MACTOYS_CLICK=x,y: with MACTOYS_SETTINGS, click Settings there (points from its top left) 2.5 s later.
    static var clickPoint: CGPoint? {
        let parts = (environment["MACTOYS_CLICK"] ?? "").split(separator: ",").compactMap { Double($0) }
        return parts.count == 2 ? CGPoint(x: parts[0], y: parts[1]) : nil
    }
    /// Test runs don't count as the first launch and don't change login items.
    static var isTest: Bool { onlyTools != nil || settingsPage != nil }

    @MainActor
    static func applyAppearance() {
        switch environment["MACTOYS_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
    }
}
