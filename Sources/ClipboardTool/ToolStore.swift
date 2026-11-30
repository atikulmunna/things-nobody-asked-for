import Foundation
import MacToysKit

/// This tool's settings, in its own defaults suite (copied from io.github.atikulmunna.glassclip the first time).
enum ToolStore {
    static let defaults = ToolDefaults.suite("clipboard", importingFrom: "io.github.atikulmunna.glassclip")
}
