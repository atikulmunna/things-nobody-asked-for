import JunkDroidCore
import SwiftUI

/// Each page has its own colour, and the droid wears it.
struct Theme: Equatable {
    var accent: Color
    var palette: DroidArt.Palette

    static let green = Theme(accent: Color(red: 0.18, green: 0.88, blue: 0.6), palette: .green)
    static let yellow = Theme(accent: Color(red: 1, green: 0.8, blue: 0.25), palette: .yellow)
    static let blue = Theme(accent: Color(red: 0.33, green: 0.69, blue: 1), palette: .blue)
    static let red = Theme(accent: Color(red: 1, green: 0.45, blue: 0.43), palette: .red)

    static func == (a: Theme, b: Theme) -> Bool { a.accent == b.accent }
}

extension AppModel.Page {
    var theme: Theme {
        switch self {
        case .caches: .green
        case .leftovers: .yellow
        case .docker: .blue
        case .uninstall: .red
        }
    }
}

extension EnvironmentValues {
    @Entry var theme = Theme.green
}
