import SwiftUI

/// Card colors: strong pigments that stand out on black. New pins take them in this order, so neighbours differ.
enum PinColor: String, CaseIterable, Identifiable {
    case phthalo, cobalt, ochre, rose, teal, moss, sky, ember, slate, sand
    var id: Self { self }
    var name: String { rawValue.capitalized }
    var color: Color { Color(hex: hex) }
    /// Yellow, orange and light green only look like themselves when bright, so those carry dark text.
    var isBright: Bool { [.ochre, .moss, .ember, .sand].contains(self) }
    var ink: Color { isBright ? .black.opacity(0.86) : .white }
    /// Deepens towards the bottom. Never lighter than the color itself, which is what makes fills look washed out.
    var fill: LinearGradient { LinearGradient(colors: [color, color.mix(with: .black, by: 0.1)], startPoint: .top, endPoint: .bottom) }
    var hex: UInt32 {
        switch self {
        case .phthalo: 0x00825A
        case .cobalt: 0x2F5BFF
        case .ochre: 0xFFB224
        case .rose: 0xD42466
        case .teal: 0x007F8E
        case .moss: 0xA4D13C
        case .sky: 0x0A72D6
        case .ember: 0xFF7438
        case .slate: 0x5C7391
        case .sand: 0xE6CD94
        }
    }
}

extension PinColor {
    /// For menus, which show pictures but not views. A ring marks the current color, as on Home.
    /// Menus are see-through, so a fine outline keeps a color visible over a card of the same one.
    func dot(chosen: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { frame in
            NSColor(color).setFill()
            NSBezierPath(ovalIn: frame.insetBy(dx: 3.5, dy: 3.5)).fill()
            NSColor.labelColor.withAlphaComponent(0.55).setStroke()
            let outline = NSBezierPath(ovalIn: frame.insetBy(dx: 3.5, dy: 3.5))
            outline.lineWidth = 1
            outline.stroke()
            if chosen {
                NSColor.labelColor.setStroke()
                let ring = NSBezierPath(ovalIn: frame.insetBy(dx: 0.75, dy: 0.75))
                ring.lineWidth = 1.5
                ring.stroke()
            }
            return true
        }
        image.accessibilityDescription = name
        return image
    }
}

/// Color circles for a repository's context menu, in two rows so the menu stays as narrow as its words.
struct ColorPalette: View {
    @Environment(Store.self) private var store
    let id: String
    var body: some View {
        let current = store.colors[id]
        row(PinColor.allCases.prefix(5), current)
        row(PinColor.allCases.dropFirst(5), current)
    }
    private func row(_ colors: ArraySlice<PinColor>, _ current: PinColor?) -> some View {
        Picker("Color", selection: Binding { current } set: { color in if let color { withAnimation { store.setColor(color, for: id) } } }) {
            ForEach(colors) { color in
                Label { Text(color.name) } icon: { Image(nsImage: color.dot(chosen: color == current)) }.tag(Optional(color))
            }
        }
        .pickerStyle(.palette).paletteSelectionEffect(.custom)
    }
}

/// Follows one repository while it is dragged to a new place in the grid on Home.
@MainActor @Observable
final class Reorder {
    private(set) var id: String?
    private var home = CGPoint.zero
    private var moved = CGSize.zero
    /// Where each place is. Places stay put while the repositories swap between them.
    @ObservationIgnored var slots: [Int: CGRect] = [:]
    /// Letting go also counts as a click on whatever is underneath, and that one shouldn't open anything.
    @ObservationIgnored private(set) var swallowsClick = false
    /// Where the colors were showing when the drag began. Their room stays there meanwhile, so the places don't move.
    private(set) var openPlace: Int?

    func offset(at index: Int) -> CGSize {
        guard let slot = slots[index] else { return moved }
        return CGSize(width: home.x + moved.width - slot.minX, height: home.y + moved.height - slot.minY)
    }
    func drag(_ dragged: String, by translation: CGSize, at point: CGPoint, in store: Store) {
        guard let index = store.pinned.firstIndex(of: dragged) else { return }
        if id == nil {
            home = slots[index]?.origin ?? .zero
            swallowsClick = true
            openPlace = store.chosenPlace
            withAnimation(.snappy(duration: 0.2)) { id = dragged }
        }
        moved = translation
        if let place = slots.first(where: { $0.value.contains(point) })?.key, place != index, place < store.pinned.count {
            withAnimation(.snappy(duration: 0.3)) { store.movePin(dragged, to: place) }
        }
    }
    func drop() {
        withAnimation(.snappy(duration: 0.28)) { id = nil }
        Task { try? await Task.sleep(for: .milliseconds(150)); swallowsClick = false }
    }
}

struct Movable: ViewModifier {
    @Environment(Store.self) private var store
    let id: String, index: Int, reorder: Reorder

    func body(content: Content) -> some View {
        let lifted = reorder.id == id
        content
            .scaleEffect(lifted ? 1.03 : 1)
            .shadow(color: .black.opacity(lifted ? 0.7 : 0), radius: 14, y: 6)
            .offset(lifted ? reorder.offset(at: index) : .zero)
            .zIndex(lifted ? 1 : 0)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("pins")) } action: { if reorder.id == nil { reorder.slots[index] = $0 } }
            .simultaneousGesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("pins"))
                .onChanged { reorder.drag(id, by: $0.translation, at: $0.location, in: store) }
                .onEnded { _ in reorder.drop() })
            .accessibilityAction(named: "Move earlier") { store.movePin(id, to: index - 1) }
            .accessibilityAction(named: "Move later") { store.movePin(id, to: index + 1) }
    }
}

/// Shakes a little for as long as it is there, like the buttons on an iPhone's Home Screen while you arrange it.
struct Jiggle: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// It rests while you work in another app.
    @Environment(\.controlActiveState) private var window
    /// Neighbours keep slightly different time, so they don't move as one.
    let place: Int
    func body(content: Content) -> some View {
        if reduceMotion || window == .inactive { content } else {
            content.phaseAnimator([-1.0, 1]) { view, side in
                view.rotationEffect(.degrees(side * 9)).offset(x: side * 0.4, y: side * (place.isMultiple(of: 2) ? 0.5 : -0.5))
            } animation: { _ in .easeInOut(duration: 0.115 + Double(place % 4) * 0.008) }
        }
    }
}

/// The colors a card can have, under the card that is being edited and as wide as it.
struct ColorDots: View {
    @Environment(Store.self) private var store
    let id: String
    var body: some View {
        HStack(spacing: 0) {
            ForEach(PinColor.allCases) { color in
                let current = store.colors[id] == color
                Button { withAnimation(.smooth(duration: 0.2)) { store.setColor(color, for: id) } } label: {
                    Circle().fill(color.color).frame(width: 15, height: 15).padding(3.5)
                        .overlay { Circle().strokeBorder(Palette.mist, lineWidth: 1.5).opacity(current ? 1 : 0) }
                        .frame(maxWidth: .infinity).frame(height: 30).contentShape(.rect)
                }
                .buttonStyle(Press()).help(color.name).accessibilityLabel(color.name).accessibilityAddTraits(current ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6).padding(.top, 6)
    }
}
