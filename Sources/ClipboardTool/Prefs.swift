import AppKit
import ServiceManagement

enum PanelPosition: String, CaseIterable, Identifiable {
    case caret, mouse, center, remembered

    var id: Self { self }

    var title: String {
        switch self {
        case .caret: "Text cursor"
        case .mouse: "Mouse pointer"
        case .center: "Center of screen"
        case .remembered: "Where you last moved it"
        }
    }
}

/// User settings, stored in UserDefaults.
@MainActor
final class Prefs: ObservableObject {
    static let shared = Prefs()

    let defaults: UserDefaults

    @Published var hotKey: KeyCombo {
        didSet { defaults.set(try? JSONEncoder().encode(hotKey), forKey: "hotKey") }
    }
    @Published var emojiHotKey: KeyCombo {
        didSet { defaults.set(try? JSONEncoder().encode(emojiHotKey), forKey: "emojiHotKey") }
    }
    @Published var copyScreenshots: Bool {
        didSet { defaults.set(copyScreenshots, forKey: "copyScreenshots") }
    }
    /// Each screenshot's file path goes into the history too, just under the picture.
    @Published var copyScreenshotPaths: Bool {
        didSet { defaults.set(copyScreenshotPaths, forKey: "copyScreenshotPaths") }
    }
    @Published var autoPaste: Bool {
        didSet { defaults.set(autoPaste, forKey: "autoPaste") }
    }
    @Published var historyLimit: Int {
        didSet { defaults.set(historyLimit, forKey: "historyLimit") }
    }
    @Published var persistHistory: Bool {
        didSet { defaults.set(persistHistory, forKey: "persistHistory") }
    }
    @Published var position: PanelPosition {
        didSet { defaults.set(position.rawValue, forKey: "position") }
    }
    @Published var paused: Bool {
        didSet { defaults.set(paused, forKey: "paused") }
    }
    var hasLaunchedBefore: Bool {
        get { defaults.bool(forKey: "hasLaunchedBefore") }
        set { defaults.set(newValue, forKey: "hasLaunchedBefore") }
    }

    private init() {
        // Demo and test runs keep their settings apart from the real ones.
        defaults = Demo.isIsolated ? UserDefaults(suiteName: "io.github.atikulmunna.glassclip.demo")! : ToolStore.defaults
        defaults.register(defaults: [
            "autoPaste": true, "copyScreenshots": true, "copyScreenshotPaths": true, "historyLimit": 50, "persistHistory": false, "position": PanelPosition.caret.rawValue,
        ])
        hotKey = defaults.data(forKey: "hotKey").flatMap { try? JSONDecoder().decode(KeyCombo.self, from: $0) }
            ?? .default
        emojiHotKey = defaults.data(forKey: "emojiHotKey").flatMap { try? JSONDecoder().decode(KeyCombo.self, from: $0) }
            ?? .defaultEmoji
        copyScreenshots = defaults.bool(forKey: "copyScreenshots")
        copyScreenshotPaths = defaults.bool(forKey: "copyScreenshotPaths")
        autoPaste = defaults.bool(forKey: "autoPaste")
        historyLimit = defaults.integer(forKey: "historyLimit")
        persistHistory = defaults.bool(forKey: "persistHistory")
        position = PanelPosition(rawValue: defaults.string(forKey: "position") ?? "") ?? .caret
        paused = defaults.bool(forKey: "paused")
    }
}
