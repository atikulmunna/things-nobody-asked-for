import SwiftUI

/// The sizes that code, changes and logs can have, in points. They all have the same one.
enum CodeSize {
    static let normal = 11.5
    static let all = [9, 10, normal, 13, 14.5, 16, 18, 20]
    /// The next bigger one (1) or smaller one (-1). At the end it stays the same.
    static func next(_ size: Double, _ step: Int) -> Double {
        (step > 0 ? all.first { $0 > size } : all.last { $0 < size }) ?? size
    }
}

extension EnvironmentValues {
    @Entry var codeSize = CodeSize.normal
}

/// Whether a page shows a file as text. Pictures and an empty page have no use for the buttons.
struct ShowsCode: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = nextValue() || value }
}

/// Two quiet buttons in the row above the code they change. The size shows beside them when it isn't the normal one.
struct ZoomButtons: View {
    @Environment(Store.self) private var store
    @State private var near = false

    var body: some View {
        HStack(spacing: 2) {
            if store.codeSize != CodeSize.normal {
                Button { store.zoom(0) } label: {
                    Text("\(Int((store.codeSize / CodeSize.normal * 100).rounded()))%").font(.small).monospacedDigit().foregroundStyle(Palette.lichen.opacity(near ? 1 : 0.55))
                        .padding(.horizontal, 5).frame(height: 26).contentShape(.rect)
                }
                .buttonStyle(.plain).help("Back to the normal size").accessibilityLabel("Normal code size")
            }
            QuietButton(symbol: "minus", name: "Smaller code", near: near) { store.zoom(-1) }.disabled(store.codeSize == CodeSize.all.first)
            QuietButton(symbol: "plus", name: "Bigger code", near: near) { store.zoom(1) }.disabled(store.codeSize == CodeSize.all.last)
        }
        .fixedSize()
        // They light up a little before the pointer is on them.
        .padding(14).contentShape(.rect).onHover { near = $0 }.padding(-14)
        .animation(.easeOut(duration: 0.15), value: near)
    }
}

/// A small round button without a background until the pointer is on it.
struct QuietButton: View {
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    let symbol: String, name: String
    var near = true, color: Color?
    let action: () -> Void

    var body: some View {
        let lit = hovering && enabled
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(color ?? (lit ? Palette.mist : Palette.lichen.opacity(!enabled ? 0.25 : near ? 1 : 0.55)))
                .frame(width: 26, height: 26).background(lit ? Palette.raised : .clear, in: .circle).contentShape(.circle)
        }
        .buttonStyle(Press()).help(name).accessibilityLabel(name)
        .onHover { hovering = $0 }
    }
}

extension View {
    /// Gives way to everything else in a row that is too narrow. The menu and its shortcuts still work then.
    func ifItFits() -> some View { ViewThatFits(in: .horizontal) { self; Color.clear.frame(width: 0, height: 0) }.layoutPriority(-1) }
}
