import Foundation
import MacToysKit

/// This tool's settings, in its own defaults suite (copied from dev.local.GlassNotch the first time).
enum ToolStore {
    static let defaults = ToolDefaults.suite("notch", importingFrom: "dev.local.GlassNotch")
}
