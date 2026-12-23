import AppKit
import SwiftUI
import Testing
@testable import Mergrove

/// Tests that open windows or share the stand-in for GitHub take turns.
@Suite(.serialized) enum OneAtATime {}

/// Drives the real views with mouse events, in a window that is never shown.
extension OneAtATime { @MainActor @Suite(.serialized) struct ClickTests {
    let store = Store(environment: ["MERGROVE_DEMO": "1"])

    func window(_ view: some View) async throws -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 1100, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.environment(store).frame(width: 1100, height: 700, alignment: .topLeading))
        window.orderBack(nil)
        try await pause(0.5)
        return window
    }
    func pause(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }
    /// Points are measured from the top left.
    func send(_ type: NSEvent.EventType, _ x: Double, _ y: Double, to window: NSWindow) {
        let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 700 - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
        window.sendEvent(event!)
    }
    func click(_ x: Double, _ y: Double, in window: NSWindow) async throws {
        send(.leftMouseDown, x, y, to: window); try await pause(0.05)
        send(.leftMouseUp, x, y, to: window); try await pause(0.3)
    }
    func drag(from a: (Double, Double), to b: (Double, Double), in window: NSWindow) async throws {
        send(.leftMouseDown, a.0, a.1, to: window)
        for i in 1...12 {
            let t = Double(i) / 12
            send(.leftMouseDragged, a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, to: window)
            try await pause(0.03)
        }
        send(.leftMouseUp, b.0, b.1, to: window); try await pause(0.4)
    }

    // Four cards a row at this width, the first row's middle about 85 points down.
    @Test func clickingACardOpensItsRepository() async throws {
        let window = try await window(HomePage()); defer { window.close() }
        try await click(150, 85, in: window)
        #expect(store.path == [.repo("northwind/atlas-api")])
    }
    @Test func draggingACardMovesItWithoutOpeningIt() async throws {
        let window = try await window(HomePage()); defer { window.close() }
        let before = store.pinned
        try await drag(from: (150, 85), to: (690, 85), in: window)
        #expect(store.pinned == [before[1], before[2], before[0]] + before[3...] && store.path.isEmpty)
        try await click(150, 85, in: window)
        #expect(store.path == [.repo(before[1])])
    }
    // While editing, the first card's colors are about 142 down and the second row's middle about 203.
    @Test func editingHappensOnTheCards() async throws {
        let window = try await window(HomePage()); defer { window.close() }
        let before = store.pinned
        store.editPins(); try await pause(0.5)
        #expect(store.chosenPlace == 0)
        try await click(115, 142, in: window)
        #expect(store.badge(before[0]) == .rose)
        try await click(400, 85, in: window)
        #expect(store.chosenPlace == 1 && store.path.isEmpty)
        // The cross of the first card, then the empty card at the end.
        try await click(257, 85, in: window)
        #expect(store.pinned == Array(before.dropFirst()) && store.chosenPin == before[1] && store.editingPins)
        try await click(400, 203, in: window)
        #expect(store.page == .repos && !store.editingPins)
    }
    @Test func draggingWhileEditing() async throws {
        let window = try await window(HomePage()); defer { window.close() }
        let before = store.pinned
        store.editPins(); try await pause(0.5)
        // Into the second row, held by its cross: that must not unpin it.
        try await drag(from: (257, 85), to: (257, 203), in: window)
        #expect(store.pinned == before[1...4] + [before[0]] + before[5...])
        #expect(store.editingPins && store.chosenPin == before[0] && store.chosenPlace == 4)
        // The colors have moved along, so the first row is back to its own height.
        try await pause(0.4)
        try await click(150, 167, in: window)
        #expect(store.chosenPlace == 4)
        try await click(150, 85, in: window)
        #expect(store.chosenPlace == 0 && store.path.isEmpty)
    }
    @Test func editingEndsWithTheLastPinOrOnAnotherPage() {
        store.show(.inbox); store.editPins(store.pinned[2])
        #expect(store.page == .home && store.chosenPlace == 2)
        store.open(.repo("northwind/atlas-api")); #expect(!store.editingPins)
        store.editPins(); #expect(store.path.isEmpty && store.editingPins)
        for id in store.pinned { store.togglePin(id) }
        #expect(!store.editingPins)
        store.editPins(); #expect(!store.editingPins && store.chosenPlace == nil)
    }
    @Test func clickingAnInboxItemStaysInTheApp() async throws {
        store.show(.inbox)
        let window = try await window(InboxPage()); defer { window.close() }
        try await click(170, 170, in: window)
        try await pause(1.2)
        #expect(store.seen.count == 1 && store.path.isEmpty && store.selected == store.seen.first?.key)
        // Read items stay while you're here and are gone when you come back.
        #expect(store.inbox.count == 4 && store.unread.count == 3)
        store.show(.home); #expect(store.inbox.count == 3)
    }
} }
