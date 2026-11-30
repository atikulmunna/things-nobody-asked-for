import Foundation
import MacToysKit

/// This tool's settings, in its own defaults suite (copied from io.github.atikulmunna.glassterm the first time).
enum ToolStore {
    static let defaults = ToolDefaults.suite("terminal", importingFrom: "io.github.atikulmunna.glassterm")
}
