import AppKit
import SwiftUI
import Testing
@testable import Mergrove

/// The row above an open file, with a clipboard and a folder of its own.
extension OneAtATime { @MainActor @Suite(.serialized) struct FileTests {
    let store = Store(environment: ["MERGROVE_DEMO": "1"]), clipboard = NSPasteboard.withUniqueName()
    let folder = FileManager.default.temporaryDirectory.appending(path: "mergrove-\(UUID().uuidString)")
    init() { store.clipboard = clipboard }

    func open(_ data: Data, as name: String = "notes.txt") async throws -> NSWindow {
        _ = NSApplication.shared
        store.kept["file/a/b/HEAD/\(name)"] = CodeFile(data, path: name); store.kept["folder/a/b/HEAD/"] = [API.Entry]()
        let window = HiddenWindow(900, 560)
        window.contentView = NSHostingView(rootView: CodeBrowser(repo: "a/b", file: name).environment(store).frame(width: 900, height: 560))
        window.orderBack(nil); try await Task.sleep(for: .seconds(0.6))
        return window
    }
    /// The last button in the row saves, and the one before it copies.
    func click(_ x: Double, in window: NSWindow) async throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 560 - 18), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            try await Task.sleep(for: .seconds(0.05))
        }
        try await Task.sleep(for: .seconds(0.4))
    }

    @Test func copiesAndSavesTheWholeFile() async throws {
        defer { clipboard.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Line ends and the empty line at the end stay as they are.
        let data = Data("one\r\n\ttwo ü 🌳\n\n".utf8), place = folder.appending(path: "copy.txt")
        var asked: [String] = []
        store.downloads.choosePlace = { asked.append($0); return place }
        let window = try await open(data); defer { window.close() }
        try await click(835, in: window)
        #expect(clipboard.string(forType: .string).map { Data($0.utf8) } == data && asked.isEmpty)
        try await click(863, in: window)
        #expect(try asked == ["notes.txt"] && Data(contentsOf: place) == data)
        #expect(try place.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties?[kLSQuarantineAgentNameKey as String] as? String == "Mergrove")
        #expect(store.notice == nil)
    }
    @Test func otherFilesCanOnlyBeSaved() async throws {
        defer { clipboard.releaseGlobally() }
        clipboard.clearContents(); clipboard.setString("before", forType: .string)
        var asked: [String] = []
        store.downloads.choosePlace = { asked.append($0); return nil }
        let window = try await open(Data([1, 0, 2, 3]), as: "tool.bin"); defer { window.close() }
        try await click(835, in: window); #expect(clipboard.string(forType: .string) == "before" && asked.isEmpty)
        // Changing your mind is no problem to report, and a place that doesn't work is one.
        try await click(863, in: window); #expect(asked == ["tool.bin"] && store.notice == nil)
        store.downloads.choosePlace = { [folder] in folder.appending(path: "missing/\($0)") }
        try await click(863, in: window); #expect(store.notice?.passed == false)
    }
    @Test func saysHowLongAFileIs() {
        func facts(_ text: String) -> String { CodeFile(Data(text.utf8), path: "a.txt").facts }
        #expect(facts("") == "Empty" && facts("a").hasPrefix("1 line, ") && facts("a\n").hasPrefix("1 line, ") && facts("a\n\nb").hasPrefix("3 lines, ") && facts("\n").hasPrefix("1 line, "))
        let size = Int64(4).formatted(.byteCount(style: .file))
        #expect(CodeFile(Data([1, 0, 2, 3]), path: "a.bin").facts == size && facts("a\nbc").hasSuffix(size))
    }
} }
