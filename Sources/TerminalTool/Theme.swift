import AppKit
import SwiftTerm

/// Colours and font for the terminal, taken from Xcode's current Font & Colour theme so the panel
/// looks like Xcode's own console.
struct TerminalTheme: Equatable {
    var background: NSColor
    var foreground: NSColor
    var selection: NSColor
    var caret: NSColor
    var font: NSFont
    var palette: [SwiftTerm.Color]

    var isDark: Bool { background.luminance < 0.5 }
}

enum XcodeTheme {
    /// The theme Xcode uses in dark or light appearance (Xcode › Settings › Themes).
    static func load(dark: Bool) -> TerminalTheme {
        let fallbackName = dark ? "Default (Dark).xccolortheme" : "Default (Light).xccolortheme"
        let key = dark ? "XCFontAndColorCurrentDarkTheme" : "XCFontAndColorCurrentTheme"
        let name = UserDefaults(suiteName: Xcode.bundleID)?.string(forKey: key) ?? fallbackName
        let theme = dictionary(named: name) ?? dictionary(named: fallbackName) ?? [:]

        let usesDefault = dictionary(named: name) == nil || name == fallbackName
        let background: NSColor
        if usesDefault && dark {
            // Xcode 27 doesn't paint Default (Dark)'s bluish theme colour: it builds the editor
            // from its own neutral grey (measured on screen, editor and console alike).
            background = NSColor(srgbRed: 0x26 / 255.0, green: 0x26 / 255.0, blue: 0x26 / 255.0, alpha: 1)
        } else {
            background = color(theme["DVTConsoleTextBackgroundColor"]) ?? (dark ? NSColor(white: 0.15, alpha: 1) : .white)
        }
        let foreground = color(theme["DVTConsoleExectuableOutputTextColor"])
            ?? color((theme["DVTSourceTextSyntaxColors"] as? [String: Any])?["xcode.syntax.plain"])
            ?? (dark ? .white : .black)
        let selection = color(theme["DVTConsoleTextSelectionColor"]) ?? .selectedTextBackgroundColor
        let caret = color(theme["DVTConsoleTextInsertionPointColor"])
            ?? color(theme["DVTSourceTextInsertionPointColor"]) ?? foreground
        let font = font(theme["DVTConsoleExectuableOutputTextFont"])
            ?? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

        let isDark = background.luminance < 0.5
        return TerminalTheme(background: background, foreground: foreground.withAlphaComponent(1),
                             selection: selection, caret: caret.withAlphaComponent(1), font: font,
                             palette: isDark ? darkPalette : lightPalette)
    }

    private static func dictionary(named name: String) -> [String: Any]? {
        var folders = [FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Developer/Xcode/UserData/FontAndColorThemes")]
        if let xcode = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Xcode.bundleID) {
            folders.append(xcode.appendingPathComponent(
                "Contents/SharedFrameworks/DVTUserInterfaceKit.framework/Versions/A/Resources/FontAndColorThemes"))
        }
        for folder in folders {
            if let dict = NSDictionary(contentsOf: folder.appendingPathComponent(name)) as? [String: Any] {
                return dict
            }
        }
        return nil
    }

    /// "0.12 0.12 0.14 1" → colour. Xcode reads these numbers as calibrated (Generic) RGB, not
    /// sRGB: Default (Dark)'s 0.1205 0.1228 0.1413 is the familiar #292A30 on screen, where sRGB
    /// would give a darker, bluer #1F1F24.
    private static func color(_ value: Any?) -> NSColor? {
        guard let text = value as? String else { return nil }
        let parts = text.split(separator: " ").compactMap { Double($0) }
        guard parts.count >= 3 else { return nil }
        return NSColor(calibratedRed: parts[0], green: parts[1], blue: parts[2], alpha: parts.count > 3 ? parts[3] : 1)
    }

    /// "SFMono-Regular - 12.0" → font. SF Mono is only reachable through the system font API.
    private static func font(_ value: Any?) -> NSFont? {
        guard let text = value as? String, let range = text.range(of: " - ", options: .backwards),
              let size = Double(text[range.upperBound...]), size > 0 else { return nil }
        let name = String(text[..<range.lowerBound])
        if name.hasPrefix("SFMono") {
            let weights: [String: NSFont.Weight] = [
                "Light": .light, "Regular": .regular, "Medium": .medium, "Semibold": .semibold,
                "Bold": .bold, "Heavy": .heavy,
            ]
            let style = name.split(separator: "-").last.map(String.init) ?? "Regular"
            return NSFont.monospacedSystemFont(ofSize: size, weight: weights[style] ?? .regular)
        }
        return NSFont(name: name, size: size)
    }

    // ANSI colours tuned to sit next to Xcode's syntax colours.
    private static let darkPalette: [SwiftTerm.Color] = [
        "3A3B44", "FC6A5D", "67C27A", "D0BF69", "6699FF", "FC5FA3", "5DD8FF", "DFDFE0",
        "6C7986", "FF8170", "8BE29A", "E8D883", "8DB5FF", "FF7AB2", "8AE6FF", "FFFFFF",
    ].map(hex)

    private static let lightPalette: [SwiftTerm.Color] = [
        "000000", "C41A16", "267A2D", "8C6C00", "1F56D6", "9B2393", "147D91", "6E6E73",
        "8E8E93", "E0362C", "2E9E3C", "A67C00", "3A72E8", "B83DB0", "1C93AA", "A1A1A6",
    ].map(hex)

    private static func hex(_ text: String) -> SwiftTerm.Color {
        let value = UInt32(text, radix: 16) ?? 0
        return SwiftTerm.Color(red8: UInt16(value >> 16 & 0xFF), green8: UInt16(value >> 8 & 0xFF), blue8: UInt16(value & 0xFF))
    }
}

extension NSColor {
    /// Relative luminance in sRGB, 0 (black) to 1 (white).
    var luminance: Double {
        guard let c = usingColorSpace(.sRGB) else { return 0 }
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
    }
}
