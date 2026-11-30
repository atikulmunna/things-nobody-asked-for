import SwiftUI

/// Shown in place of a tool's settings while the tool is switched off.
public struct ToolOffView: View {
    let name: String

    public init(name: String) {
        self.name = name
    }

    public var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "power")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text("\(name) is off")
                .font(.headline)
            Text("Switch it on above to use it and change its settings.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
