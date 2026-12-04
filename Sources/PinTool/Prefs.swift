import AppKit
import ServiceManagement

/// User settings, stored in UserDefaults.
@MainActor
final class Prefs: ObservableObject {
    static let shared = Prefs()

    /// Ready-made border colours (Apple's system colours), shown as swatches in Settings.
    static let presets: [(name: String, hex: String)] = [
        ("Blue", "#0A84FF"), ("Purple", "#BF5AF2"), ("Pink", "#FF375F"), ("Red", "#FF453A"),
        ("Orange", "#FF9F0A"), ("Yellow", "#FFD60A"), ("Green", "#30D158"), ("Teal", "#40C8E0"),
        ("Graphite", "#8E8E93"), ("White", "#FFFFFF"),
    ]
    static let thicknessRange: ClosedRange<Double> = 1...20

    let defaults: UserDefaults

    @Published var hotKey: KeyCombo {
        didSet { defaults.set(try? JSONEncoder().encode(hotKey), forKey: "hotKey") }
    }
    @Published var showBorder: Bool {
        didSet { defaults.set(showBorder, forKey: "showBorder") }
    }
    /// Follow the accent colour from System Settings › Appearance instead of `borderHex`.
    @Published var useAccentColor: Bool {
        didSet { defaults.set(useAccentColor, forKey: "useAccentColor") }
    }
    @Published var borderHex: String {
        didSet { defaults.set(borderHex, forKey: "borderHex") }
    }
    /// In points, outside the window's edge.
    @Published var borderWidth: Double {
        didSet { defaults.set(borderWidth, forKey: "borderWidth") }
    }
    @Published var borderOpacity: Double {
        didSet { defaults.set(borderOpacity, forKey: "borderOpacity") }
    }
    @Published var roundedCorners: Bool {
        didSet { defaults.set(roundedCorners, forKey: "roundedCorners") }
    }
    @Published var playSounds: Bool {
        didSet { defaults.set(playSounds, forKey: "playSounds") }
    }
    /// While a pinned window is on another Space (you switched desktops or went into a full-screen
    /// app), show its live view where you are, on top.
    @Published var followSpaces: Bool {
        didSet { defaults.set(followSpaces, forKey: "followSpaces") }
    }
    var hasLaunchedBefore: Bool {
        get { defaults.bool(forKey: "hasLaunchedBefore") }
        set { defaults.set(newValue, forKey: "hasLaunchedBefore") }
    }

    /// The border's colour with its opacity.
    var borderColor: NSColor {
        let base = useAccentColor ? NSColor.controlAccentColor : (NSColor(hex: borderHex) ?? .systemBlue)
        return base.withAlphaComponent(borderOpacity)
    }

    private init() {
        defaults = Demo.isIsolated ? UserDefaults(suiteName: "io.github.atikulmunna.glasspin.demo")! : ToolStore.defaults
        defaults.register(defaults: [
            "showBorder": true, "useAccentColor": true, "borderHex": "#FF9F0A", "borderWidth": 4.0,
            "borderOpacity": 1.0, "roundedCorners": true, "playSounds": true, "followSpaces": true,
        ])
        hotKey = defaults.data(forKey: "hotKey").flatMap { try? JSONDecoder().decode(KeyCombo.self, from: $0) } ?? .default
        showBorder = defaults.bool(forKey: "showBorder")
        useAccentColor = defaults.bool(forKey: "useAccentColor")
        borderHex = defaults.string(forKey: "borderHex") ?? "#FF9F0A"
        borderWidth = min(max(defaults.double(forKey: "borderWidth"), Self.thicknessRange.lowerBound), Self.thicknessRange.upperBound)
        borderOpacity = min(max(defaults.double(forKey: "borderOpacity"), 0.1), 1)
        roundedCorners = defaults.bool(forKey: "roundedCorners")
        playSounds = defaults.bool(forKey: "playSounds")
        followSpaces = defaults.bool(forKey: "followSpaces")
    }
}

extension NSColor {
    /// "#RRGGBB" in sRGB.
    convenience init?(hex: String) {
        var digits = hex.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    var hexString: String {
        guard let rgb = usingColorSpace(.sRGB) else { return "#0A84FF" }
        func byte(_ component: CGFloat) -> Int { Int((min(max(component, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(rgb.redComponent), byte(rgb.greenComponent), byte(rgb.blueComponent))
    }
}
