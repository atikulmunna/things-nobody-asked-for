import AppKit

/// Switches for testing and screenshots.
///
///   GLASSPIN_TRACE=1             log pins, focus changes and capture to stderr
///   GLASSPIN_PIN=<id>[,<id>]     pin these window numbers (from CGWindowList) at launch
///   GLASSPIN_SETTINGS=1          open Settings at launch
///   GLASSPIN_APPEARANCE=light|dark
@MainActor
enum Demo {
    private static let environment = ProcessInfo.processInfo.environment

    static var windowsToPin: [CGWindowID] {
        (environment["GLASSPIN_PIN"] ?? "").split(separator: ",").compactMap { CGWindowID($0.trimmingCharacters(in: .whitespaces)) }
    }
    static var opensSettings: Bool { environment["GLASSPIN_SETTINGS"] != nil }
    /// Test runs keep their settings apart from the real ones and skip the first-launch window.
    static var isIsolated: Bool { !windowsToPin.isEmpty || opensSettings }

    static func applyAppearance() {
        switch environment["GLASSPIN_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
    }
}

enum Trace {
    static let isOn = ProcessInfo.processInfo.environment["GLASSPIN_TRACE"] != nil

    static func log(_ message: @autoclosure () -> String) {
        guard isOn else { return }
        FileHandle.standardError.write(Data("GlassPin: \(message())\n".utf8))
    }
}
