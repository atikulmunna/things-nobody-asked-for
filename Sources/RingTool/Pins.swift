import AppKit
import Combine
import MacToysKit

/// An app, folder or file on the outer ring.
struct Pin: Codable, Hashable {
    var path: String

    var id: String { path }
    var isApp: Bool { path.hasSuffix(".app") }
    var title: String { FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "") }

    /// 72 pt artwork. App icons carry their own margins; folders are drawn to match.
    /// What decides how the icon looks, cheap to read: a folder's colour, symbol and tags (macOS 26 keeps
    /// them in extended attributes) or custom icon, and an app's date (an update can bring a new icon).
    var iconSignature: String {
        var parts = ["com.apple.FinderInfo", "com.apple.icon.folder#S", "com.apple.metadata:_kMDItemUserTags"].map { name -> String in
            let n = getxattr(path, name, nil, 0, 0, 0)
            guard n > 0 else { return "-" }
            var bytes = [UInt8](repeating: 0, count: n)
            return getxattr(path, name, &bytes, n, 0, 0) == n ? Data(bytes).base64EncodedString() : "?"
        }
        if !isApp { parts.append(FolderTint.hasContents(path) ? "full" : "empty") }
        for file in isApp ? [path] : [path + "/Icon\r"] {
            if let date = (try? FileManager.default.attributesOfItem(atPath: file))?[.modificationDate] as? Date { parts.append("\(date.timeIntervalSinceReferenceDate)") }
        }
        return parts.joined(separator: "|")
    }

    func image() -> NSImage {
        let icon = FolderTint.icon(for: path) ?? NSWorkspace.shared.icon(forFile: path), inset: CGFloat = isApp ? 2 : 6
        return NSImage(size: NSSize(width: 72, height: 72), flipped: false) { icon.draw(in: $0.insetBy(dx: inset, dy: inset)); return true }
    }

    /// Opens it in front of every other window: a running app comes forward (and reopens its window
    /// if it has none), a folder opens in Finder.
    @MainActor static func openInFront(_ url: URL) {
        let config = NSWorkspace.OpenConfiguration(); config.activates = true
        if url.pathExtension == "app" { NSWorkspace.shared.openApplication(at: url, configuration: config) } else { NSWorkspace.shared.open(url, configuration: config) }
    }
}

enum GlassStyle: String, CaseIterable {
    case dock, waterdrop, frosted, clear
    var title: String { switch self { case .dock: "Like the Dock"; case .waterdrop: "Waterdrop"; case .frosted: "Frosted"; case .clear: "Clear" } }
    /// Bend width, bend amount, frost at the rim, distance over which full frost sets in.
    var lens: SIMD4<Float> {
        switch self { case .dock: [15, 17, 0.6, 16]; case .waterdrop: [34, 46, 0.11, 36]; case .frosted: [12, 8, 1, 10]; case .clear: [20, 28, 0, 16] }
    }
    /// How the glass itself is lit, so each style reads differently even over a plain window: how far
    /// the light falls off from the rim, the bright rim line, the sheen, and the shading.
    var face: SIMD4<Float> {
        switch self {
        case .dock: [34, 1, 1, 1]            // measured against the Dock
        case .waterdrop: [50, 1.35, 1.9, 0.7] // a rounded, glossy drop
        case .frosted: [22, 0.75, 0.6, 0.2]  // a flat, milky pane
        case .clear: [24, 1.3, 0.85, 0.8]    // hardly there but for its bright edge; shaded enough for white tool icons
        }
    }
    func blur(frost: Double) -> Double {
        let base = 0.2 + 10.5 * pow(frost, 1.3)
        switch self { case .dock: return base; case .waterdrop: return base * 0.6; case .frosted: return 12 + 10 * frost; case .clear: return 0 }
    }
    /// Contrast and lift applied to what is behind the glass.
    func tone(frost: Double, dark: Bool) -> (Float, Float) {
        // The dark values for `dock` were measured from the Dock: white shows as 69% grey, black as 5%.
        let f = Float(min(1, max(0, (frost - 0.2) / 0.8)))
        switch self {
        case .dock: return dark ? (0.645 - 0.1 * f, 0.05) : (0.92 - 0.05 * f, 0.045)
        case .waterdrop: return dark ? (0.76 - 0.08 * f, 0.04) : (0.95 - 0.04 * f, 0.04)
        case .frosted: return dark ? (0.42 - 0.06 * f, 0.17 + 0.04 * f) : (0.56 - 0.08 * f, 0.4 + 0.06 * f)
        case .clear: return dark ? (0.86, 0.02) : (0.98, 0.02)
        }
    }
    /// Colour saturation of what shows through.
    func saturation(dark: Bool) -> Double {
        switch self { case .dock: dark ? 1.6 : 1.35; case .waterdrop: dark ? 1.75 : 1.5; case .frosted: 1.15; case .clear: 1.2 }
    }
}
enum GlassTheme: String, CaseIterable { case system, dark, light
    var title: String { switch self { case .system: "Match System"; case .dark: "Dark"; case .light: "Light" } }
}
enum EdgeLength: String, CaseIterable { case short, medium, long, full
    var title: String { switch self { case .short: "Short"; case .medium: "Medium"; case .long: "Long"; case .full: "Extra Long" } }
    /// Half the resting edge's length, in design units.
    var half: Double { switch self { case .short: 56; case .medium: 96; case .long: 160; case .full: 235 } }
}
enum EdgeLook: String, CaseIterable { case hidden, faint, visible
    var title: String { switch self { case .hidden: "Hidden"; case .faint: "Faint"; case .visible: "Visible" } }
    var opacity: Double { switch self { case .hidden: 0; case .faint: 0.38; case .visible: 0.85 } }
}

/// The pins and settings, in macToys' defaults suite for Glass Ring (imported once from the
/// standalone GlassRing's). Nothing else is stored: no history, no usage counts.
@MainActor
final class Store: ObservableObject {
    static let shared = Store()
    private let defaults = Preview.isOn ? Preview.scratchDefaults() : ToolDefaults.suite("ring", importingFrom: "dev.local.GlassRing")
    var onLook: (() -> Void)?, onPlace: (() -> Void)?, onTools: (() -> Void)?

    /// In the order you arranged them. New apps go after the last app, anything else at the end.
    var pins: [Pin] { willSet { objectWillChange.send() } didSet { save() } }
    var frost: Double { willSet { objectWillChange.send() } didSet { defaults.set(frost, forKey: "frost"); onLook?() } }
    var style: GlassStyle { willSet { objectWillChange.send() } didSet { defaults.set(style.rawValue, forKey: "glassStyle"); onLook?() } }
    var theme: GlassTheme { willSet { objectWillChange.send() } didSet { defaults.set(theme.rawValue, forKey: "glassTheme"); onLook?() } }
    var edgeLength: EdgeLength { willSet { objectWillChange.send() } didSet { defaults.set(edgeLength.rawValue, forKey: "edgeLength"); onLook?() } }
    var edgeLook: EdgeLook { willSet { objectWillChange.send() } didSet { defaults.set(edgeLook.rawValue, forKey: "edgeLook"); onLook?() } }
    /// No glass behind the pins; they float on the screen. The tools keep theirs.
    var floating: Bool { willSet { objectWillChange.send() } didSet { defaults.set(floating, forKey: "floatingPins"); onLook?() } }
    var onLeft: Bool { willSet { objectWillChange.send() } didSet { defaults.set(onLeft, forKey: "onLeft"); onPlace?() } }
    /// The tools on the inner wheel, in the order you arranged them; one switched on joins at the end.
    private(set) var tools: [WheelTool] { willSet { objectWillChange.send() } didSet { defaults.set(tools.map(\.rawValue), forKey: "tools"); onTools?() } }
    func canToggle(_ t: WheelTool) -> Bool { tools.contains(t) ? tools.count > 1 : tools.count < WheelTool.limit }
    func toggle(_ t: WheelTool) { if canToggle(t) { tools = tools.contains(t) ? tools.filter { $0 != t } : tools + [t] } }
    /// The same tools in a new order (dragged around the wheel).
    func reorder(_ order: [WheelTool]) { if order.count == tools.count, Set(order) == Set(tools) { tools = order } }
    var delay: Double { willSet { objectWillChange.send() } didSet { defaults.set(delay, forKey: "openDelay") } }
    var haptics: Bool { willSet { objectWillChange.send() } didSet { defaults.set(haptics, forKey: "haptics") } }

    private init() {
        defaults.register(defaults: ["frost": 0.2, "openDelay": 0.12, "haptics": true])
        frost = defaults.double(forKey: "frost"); delay = defaults.double(forKey: "openDelay"); haptics = defaults.bool(forKey: "haptics")
        let stored = defaults
        func saved<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String { stored.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback }
        style = saved("glassStyle", .dock); theme = saved("glassTheme", .system); edgeLength = saved("edgeLength", .medium); edgeLook = saved("edgeLook", .faint); onLeft = defaults.bool(forKey: "onLeft"); floating = defaults.bool(forKey: "floatingPins")
        let chosen = stored.stringArray(forKey: "tools")?.compactMap(WheelTool.init), usable = chosen.map { c in c.filter(WheelTool.available.contains) } ?? WheelTool.available
        tools = Array((usable.isEmpty ? WheelTool.available : usable).prefix(WheelTool.limit))
        let list = defaults.stringArray(forKey: "pinnedPaths").map { $0.map(Pin.init(path:)) } ?? Self.fromVersion01(defaults.data(forKey: "pins")) ?? Self.starter()
        pins = list
        save()
    }
    private func save() { defaults.set(pins.map(\.path), forKey: "pinnedPaths") }

    /// 0.1 kept tools among the pins; they have their own wheel now.
    private static func fromVersion01(_ data: Data?) -> [Pin]? {
        guard let data, let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        return list.compactMap { ($0["item"] as? [String: Any])?["path"] as? String }.map(Pin.init(path:))
    }

    /// A first set to try the ring with: common apps and folders that exist on this Mac.
    private static func starter() -> [Pin] {
        func app(_ ids: String...) -> Pin? { ids.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first.map { Pin(path: $0.path) } }
        func folder(_ name: String) -> Pin? { let path = NSHomeDirectory() + "/" + name; return FileManager.default.fileExists(atPath: path) ? Pin(path: path) : nil }
        let list = [app("com.brave.Browser", "com.google.Chrome", "com.apple.Safari"), app("dev.zed.Zed", "com.microsoft.VSCode", "com.apple.dt.Xcode"), app("com.mitchellh.ghostty", "com.apple.Terminal"),
                    app("com.apple.Music"), folder("Developer"), folder("Documents"), folder("Downloads")]
        return list.compactMap { $0 }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}
