import AppKit
import SwiftUI
import Testing
@testable import Mergrove

/// Making code, changes and logs bigger and smaller.
extension OneAtATime { @MainActor @Suite(.serialized) struct CodeSizeTests {
    let store = Store(environment: ["MERGROVE_DEMO": "1"])

    /// Follows the store's size, as the main window does.
    struct Sized<Content: View>: View {
        let store: Store
        @ViewBuilder let content: Content
        var body: some View { content.environment(store).environment(\.codeSize, store.codeSize) }
    }
    func show(_ view: some View, width: Double = 900) async throws -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: width, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Sized(store: store) { view }.frame(width: width, height: 560))
        window.orderBack(nil)
        try await pause(0.6)
        return window
    }
    func pause(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }
    func scroller(_ view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let found = view as? NSScrollView, (found.documentView?.frame.height ?? 0) > 900 { return found }
        return view.subviews.lazy.compactMap(scroller).first
    }

    @Test func sizesGoUpAndDownAndAreKept() throws {
        let name = "mergrove-tests-size", kept = try #require(UserDefaults(suiteName: name)); defer { kept.removePersistentDomain(forName: name) }
        kept.removePersistentDomain(forName: name)
        let first = Store(environment: [:], defaults: kept)
        #expect(first.codeSize == CodeSize.normal)
        first.zoom(1); first.zoom(1); #expect(first.codeSize == 14.5)
        #expect(Store(environment: [:], defaults: kept).codeSize == 14.5)
        for _ in 0..<20 { first.zoom(1) }; #expect(first.codeSize == 20)
        for _ in 0..<20 { first.zoom(-1) }; #expect(first.codeSize == 9)
        first.zoom(0); #expect(Store(environment: [:], defaults: kept).codeSize == CodeSize.normal)
        // Something else in the settings, or nothing, is no reason for tiny letters.
        kept.set(400, forKey: "codeSize"); #expect(Store(environment: [:], defaults: kept).codeSize == CodeSize.normal)
    }

    @Test func aLogKeepsItsPlace() async throws {
        let lines = (1...4000).map { LogText.Line(text: "Line \($0)", isError: false, isHeading: false) }
        let window = try await show(TextPane(lines: lines)); defer { window.close() }
        let scroll = try #require(scroller(window.contentView)), text = try #require(scroll.documentView as? NSTextView)
        func top() -> Int {
            let at = text.characterIndexForInsertion(at: NSPoint(x: 18, y: max(text.visibleRect.minY, 14) + 3))
            return text.string.utf16.prefix(at).count { $0 == 10 } + 1
        }
        func letters() -> Double { Double((text.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize ?? 0) }
        store.zoom(1); try await pause(0.3)
        #expect(letters() == 13 && top() == 1)
        text.scrollRangeToVisible((text.string as NSString).range(of: "Line 2000\n")); try await pause(0.3)
        let before = top()
        #expect(before > 1900)
        for step in [1, 1, 1, -1, -1, 0, -1] {
            store.zoom(step); try await pause(0.3)
            #expect(abs(top() - before) <= 1, "line \(top()) instead of \(before) at \(store.codeSize) points")
            #expect(letters() == store.codeSize)
        }
    }

    @Test(arguments: [1, 15]) func changesKeepTheirPlace(steps: Int) async throws {
        // Three added lines, a few below the first line in sight.
        let lines = (1...380).map { DiffLine(kind: (173...175).contains($0) ? .added : .same, old: $0, new: $0, text: "line \($0)") }
        let files = ["a.txt", "b.txt"].map { FileChange(id: $0, previous: nil, additions: 0, deletions: 0, lines: $0 == "a.txt" ? lines : []) }
        let window = try await show(ChangesView(files: files, total: 2)); defer { window.close() }
        let view = try #require(window.contentView), scroll = try #require(scroller(view)), clip = scroll.contentView
        /// How far below the top the green begins, as drawn. The list only guesses how tall it is, so its numbers don't tell.
        func green() -> Double? {
            guard let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
            view.cacheDisplay(in: view.bounds, to: picture)
            let scale = Double(picture.pixelsHigh) / view.bounds.height
            return (0..<picture.pixelsHigh).first { y in
                guard let color = picture.colorAt(x: Int(700 * scale), y: y)?.usingColorSpace(.sRGB) else { return false }
                return color.greenComponent > color.redComponent + 0.05 && color.greenComponent > color.blueComponent + 0.03
            }.map { Double($0) / scale }
        }
        // In one jump, or bit by bit, which lets the list measure every line on the way.
        for step in 1...steps { clip.scroll(to: NSPoint(x: 0, y: 2900 / steps * step)); scroll.reflectScrolledClipView(clip); try await pause(0.05) }
        try await pause(0.3)
        let above = try #require(green(), "no green in sight") / CodeSize.normal
        for step in [1, 1, 1, 0, -1, -1, 1, 1] {
            store.zoom(step); try await pause(0.4)
            let now = green()
            #expect(now.map { abs($0 - above * store.codeSize) < 30 } == true, "\(now ?? -1) points down instead of about \(above * store.codeSize), at \(store.codeSize)")
        }
    }

    @Test func theButtonsWork() async throws {
        let run = try #require(store.repos["northwind/ledger"]?.run)
        store.kept["run/northwind/ledger/344"] = run
        for job in run.jobs { store.kept["log/northwind/ledger/\(job.id)"] = JobLog(lines: [LogText.Line(text: "Done", isError: false, isHeading: false)]) }
        let window = try await show(RunPage(repo: "northwind/ledger", id: 344)); defer { window.close() }
        func click(_ x: Double) async throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 560 - 46), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
                try await pause(0.05)
            }
            try await pause(0.2)
        }
        // "Run failed jobs again" sits to the right of them.
        let again = 172.0
        try await click(857 - again); #expect(store.codeSize == 13)
        try await click(829 - again); #expect(store.codeSize == 11.5)
        try await click(829 - again); #expect(store.codeSize == 10)
        // The size beside them leads back to normal.
        try await click(796 - again); #expect(store.codeSize == 11.5)
    }

    @Test func biggerWorksWithoutShift() async throws {
        let window = try await show(MainView()); defer { window.close() }
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                   characters: "=", charactersIgnoringModifiers: "=", isARepeat: false, keyCode: 24)!
        #expect(window.performKeyEquivalent(with: key) && store.codeSize == 13)
    }
} }
