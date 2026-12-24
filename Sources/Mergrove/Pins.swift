import SwiftUI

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

    func offset(at index: Int) -> CGSize {
        guard let slot = slots[index] else { return moved }
        return CGSize(width: home.x + moved.width - slot.minX, height: home.y + moved.height - slot.minY)
    }
    func drag(_ dragged: String, by translation: CGSize, at point: CGPoint, in store: Store) {
        guard let index = store.pinned.firstIndex(of: dragged) else { return }
        if id == nil {
            home = slots[index]?.origin ?? .zero
            swallowsClick = true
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
