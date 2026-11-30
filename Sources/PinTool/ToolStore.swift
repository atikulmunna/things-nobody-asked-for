import Foundation
import MacToysKit

/// This tool's settings, in its own defaults suite (copied from io.github.atikulmunna.glasspin the first time).
enum ToolStore {
    static let defaults = ToolDefaults.suite("pin", importingFrom: "io.github.atikulmunna.glasspin")
}
