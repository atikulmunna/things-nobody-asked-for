import Foundation
import ServiceManagement

@MainActor
final class Prefs {
    static let shared = Prefs()
    /// Test runs (GLASSTERM_OPEN=1) keep their settings apart, so they never move your panel.
    private let defaults = Demo.isOn ? UserDefaults(suiteName: "io.github.atikulmunna.glassterm.demo")! : ToolStore.defaults

    /// The panel's height in points, kept across launches (VS Code keeps its panel size too).
    var panelHeight: CGFloat {
        get {
            let stored = defaults.double(forKey: "panelHeight")
            return stored > 0 ? stored : 300
        }
        set { defaults.set(Double(newValue), forKey: "panelHeight") }
    }

    /// The width of a left or right panel.
    var panelWidth: CGFloat {
        get {
            let stored = defaults.double(forKey: "panelWidth")
            return stored > 0 ? stored : 480
        }
        set { defaults.set(Double(newValue), forKey: "panelWidth") }
    }

    var panelPosition: PanelPosition {
        get { defaults.string(forKey: "panelPosition").flatMap(PanelPosition.init) ?? .bottom }
        set { defaults.set(newValue.rawValue, forKey: "panelPosition") }
    }

    var hasLaunchedBefore: Bool {
        get { defaults.bool(forKey: "hasLaunchedBefore") }
        set { defaults.set(newValue, forKey: "hasLaunchedBefore") }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("GlassTerm: could not change Open at Login: \(error)")
            }
        }
    }
}
