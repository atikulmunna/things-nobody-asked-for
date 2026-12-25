import AppKit
import SwiftUI
import Testing
@testable import Mergrove

/// Tests that open windows or share the stand-in for GitHub take turns.
@Suite(.serialized) enum OneAtATime {}

/// A window for tests that stays out of the way of whoever is working on that Mac: off every screen, never in front,
/// and see-through in case macOS moves it back, which it does with every titled window when it's made.
final class HiddenWindow: NSWindow {
    convenience init(_ width: Double, _ height: Double) {
        self.init(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        Self.hide(self); setFrameOrigin(NSPoint(x: -20000, y: 0))
    }
    static func hide(_ window: NSWindow) { window.alphaValue = 0; window.ignoresMouseEvents = true; window.animationBehavior = .none }
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
    override func orderFront(_ sender: Any?) { orderBack(sender) }
    override func makeKeyAndOrderFront(_ sender: Any?) { orderBack(sender) }
    override func beginSheet(_ sheet: NSWindow, completionHandler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        Self.hide(sheet); super.beginSheet(sheet, completionHandler: completionHandler)
    }
    override func addChildWindow(_ child: NSWindow, ordered place: NSWindow.OrderingMode) { Self.hide(child); super.addChildWindow(child, ordered: place) }
}

/// Drives the real views with mouse events, in a window that is never shown.
extension OneAtATime { @MainActor @Suite(.serialized) struct ClickTests {
    let store = Store(environment: ["MERGROVE_DEMO": "1"])

    func window(_ view: some View) async throws -> NSWindow {
        _ = NSApplication.shared
        let window = HiddenWindow(1100, 700)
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

    @Test func testWindowsStayOffTheScreen() async throws {
        let window = try await window(HomePage()); defer { window.close() }
        func isSeen() -> Bool { NSScreen.screens.contains { $0.frame.intersects(window.frame) } }
        #expect(!isSeen())
        try await click(1000, 650, in: window); window.makeKeyAndOrderFront(nil)
        #expect(!isSeen() && !NSApp.isActive)
    }
    // Four pins a row at this width, the first row's middle about 78 points down and the second's 136.
    @Test func clickingAPinOpensItsRepository() async throws {
        let window = try await window(HomePage()); defer { window.close() }
        try await click(150, 78, in: window)
        #expect(store.path == [.repo("northwind/atlas-api")])
    }
    @Test func theColumnBesideTheReadmeLeadsToMore() async throws {
        store.open(.repo("northwind/atlas-api"))
        let window = try await window(RepoPage(id: "northwind/atlas-api", tab: .readme)); defer { window.close() }
        // Its first line says "Releases", at the right and under the tabs, and below that is the latest one.
        try await click(850, 238, in: window)
        #expect(store.path == [.repo("northwind/atlas-api", .releases)])
        try await click(400, 295, in: window)
        #expect(store.path == [.repo("northwind/atlas-api", .releases), .release("northwind/atlas-api", 34)])
    }
    @Test func theNumbersAboveTheGraphChooseWhatItShows() async throws {
        store.open(.repo("northwind/atlas-api", .people))
        let window = try await window(RepoPage(id: "northwind/atlas-api", tab: .people)); defer { window.close() }
        try await click(164, 256, in: window)
        #expect(store.measure == .added && store.span == .all)
        try await click(830, 242, in: window)
        #expect(store.measure == .added && store.span == .quarter)
        // The first person below the graph is the one who added most in that time.
        let team = try #require(store.samplePage("team/northwind/atlas-api") as? Team)
        try await click(132, 510, in: window)
        #expect(store.path.last == .contributor("northwind/atlas-api", team.lines(.quarter, .added)[0].id))
    }
    @Test func aClosedPartOfAReadmeOpensWithAClick() async throws {
        final class Opened { var links: [String] = [] }
        let opened = Opened(), text = "<details>\n<summary>More</summary>\n\n[One link that is wide enough](https://a.com/1)\n\n</details>"
        let window = try await window(MarkdownView(source: text, repo: "a/b").frame(width: 300, alignment: .leading).environment(\.openURL, OpenURLAction { opened.links.append($0.absoluteString); return .handled })); defer { window.close() }
        try await click(40, 36, in: window); #expect(opened.links.isEmpty)
        try await click(30, 8, in: window); try await pause(0.4)
        try await click(40, 36, in: window); #expect(opened.links == ["https://a.com/1"])
        try await click(30, 8, in: window); try await pause(0.4)
        try await click(40, 36, in: window); #expect(opened.links.count == 1)
    }
    @Test func linksInAReadmeTakeTheClickOnEveryLine() async throws {
        final class Opened { var links: [String] = [] }
        let opened = Opened(), text = "See [the branch](https://a.com/1) and [a link that is far too long for one line](https://a.com/2)\n\n| Tool |\n|---|\n| [`one`](https://a.com/3) |"
        let window = try await window(MarkdownView(source: text, repo: "a/b").frame(width: 260).environment(\.openURL, OpenURLAction { opened.links.append($0.absoluteString); return .handled }))
        defer { window.close() }
        for (x, y) in [(50.0, 8.0), (180, 8), (60, 28), (10, 82)] { try await click(x, y, in: window) }
        #expect(opened.links == ["https://a.com/1", "https://a.com/2", "https://a.com/2", "https://a.com/3"])
        // The word beside a link. On macOS 26 words you can select wait for a real mouse to let go, and that would stop the test here.
        if #available(macOS 27, *) { try await click(10, 8, in: window); #expect(opened.links.count == 4) }
    }
    @Test func clickingAStepShowsOnlyItsLog() async throws {
        let window = try await window(RunPage(repo: "northwind/ledger", id: 344)); defer { window.close() }
        func log() -> String {
            func find(_ view: NSView) -> NSTextView? { view as? NSTextView ?? view.subviews.lazy.compactMap(find).first }
            return window.contentView.flatMap(find)?.string ?? ""
        }
        let whole = log()
        #expect(whole.contains("swift build --build-tests") && whole.contains("swift test --filter IntegrationTests"))
        // The third step of the job that failed, then the same one again, then another and the job itself.
        try await click(150, 250, in: window)
        #expect(log().hasPrefix("Run swift test --skip IntegrationTests") && whole.contains(log()) && !log().contains("--filter"))
        try await click(150, 250, in: window)
        #expect(log() == whole)
        try await click(150, 275, in: window)
        #expect(log().hasPrefix("Run swift test --filter IntegrationTests"))
        try await click(150, 164, in: window)
        #expect(log() == whole)
    }
    @Test func draggingAPinMovesItWithoutOpeningIt() async throws {
        let window = try await window(HomePage()); defer { window.close() }
        let before = store.pinned
        try await drag(from: (150, 78), to: (690, 78), in: window)
        #expect(store.pinned == [before[1], before[2], before[0]] + before[3...] && store.path.isEmpty)
        try await click(150, 78, in: window)
        #expect(store.path == [.repo(before[1])])
    }
    @Test func editingHappensOnThePins() async throws {
        let window = try await window(HomePage()); defer { window.close() }
        let before = store.pinned
        store.editPins(); try await pause(0.5)
        #expect(store.chosenPlace == 0)
        try await click(400, 78, in: window)
        #expect(store.chosenPlace == 1 && store.path.isEmpty)
        // The cross of the first pin, then the empty place at the end.
        try await click(259, 78, in: window)
        #expect(store.pinned == Array(before.dropFirst()) && store.chosenPin == before[1] && store.editingPins)
        try await click(940, 136, in: window)
        #expect(store.page == .repos && !store.editingPins)
    }
    @Test func draggingWhileEditing() async throws {
        let window = try await window(HomePage()); defer { window.close() }
        let before = store.pinned
        store.editPins(); try await pause(0.5)
        // Into the second row, held by its cross: that must not unpin it.
        try await drag(from: (259, 78), to: (259, 136), in: window)
        #expect(store.pinned == before[1...4] + [before[0]] + before[5...])
        #expect(store.editingPins)
        try await click(150, 136, in: window)
        #expect(store.chosenPlace == 4)
        try await click(150, 78, in: window)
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
    @Test func narrowTabsShowIcons() async throws {
        final class Choice { var part = ThreadPart.talk }
        struct Strip: View {
            let choice: Choice
            @State private var part = ThreadPart.talk
            var body: some View {
                Tabs(items: [(.talk, "Conversation", .talk), (.commits, "Commits 6", .commits), (.changes, "Changes 9", .changes), (.checks, "Checks 7", .checks)], selection: $part)
                    .frame(width: 250, alignment: .leading).onChange(of: part) { choice.part = part }
            }
        }
        let choice = Choice(), window = try await window(Strip(choice: choice)); defer { window.close() }
        // The open tab keeps its name and the icons follow it closely.
        try await click(138, 14, in: window); #expect(choice.part == .commits)
        try await click(8, 14, in: window); #expect(choice.part == .talk)
        try await click(220, 14, in: window); #expect(choice.part == .checks)
    }
    @Test func clickingAnInboxItemStaysInTheApp() async throws {
        store.show(.inbox)
        let all = store.inbox.count, new = store.unread.count
        let window = try await window(InboxPage()); defer { window.close() }
        try await click(170, 170, in: window)
        let first = try #require(store.selected)
        #expect(Array(store.seen.keys) == [first] && store.path.isEmpty && store.unread.count == new - 1)
        // It keeps its place while it's open, and goes to the read ones with the next.
        #expect(store.inboxGroups.flatMap(\.items).count == new && store.readItems.count == all - new)
        try await click(170, 230, in: window)
        #expect(store.selected != first && store.unread.count == new - 2 && store.readItems.contains { $0.id == first })
        // And both are still there when you come back.
        store.show(.home); #expect(store.inbox.count == all && store.readItems.count == all - new + 2)
    }
    @Test func theRestOfTheUnreadIsInTheInbox() async throws {
        let more = InboxItem(id: "7", isPullRequest: false, title: "One more", repo: "northwind/ledger", reason: "New reply", date: .now, target: .repo("northwind/ledger"))
        store.take(store.inbox + [more])
        let window = try await window(HomePage()); defer { window.close() }
        // Under the six rows that fit.
        try await click(700, 588, in: window)
        #expect(store.page == .inbox)
    }
} }
