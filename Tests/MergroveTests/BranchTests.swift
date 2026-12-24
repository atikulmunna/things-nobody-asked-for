import AppKit
import SwiftUI
import Testing
@testable import Mergrove

extension OneAtATime { @MainActor @Suite(.serialized) struct BranchTests {
    let store: Store
    init() {
        FakeGitHub.sent = []; FakeGitHub.answer = (200, "{}")
        FakeGitHub.route = { line, body, _ in
            if line.contains("matching-refs/heads/feature/x") { return (200, #"[{"ref":"refs/heads/feature/x"},{"ref":"refs/heads/feature/x-2"}]"#) }
            if line.contains("matching-refs") { return (200, "[]") }
            if line.hasSuffix("/readme?ref=feature/x") { return (200, "# From the branch") }
            if line.hasSuffix("/readme?ref=bare") { return (404, "{}") }
            let many = body.contains(#""big""#)
            return (200, """
                {"data":{"repository":{"defaultBranchRef":{"name":"main"},"refs":{"totalCount":\(many ? 900 : 3),"nodes":[
                {"name":"feature/x","target":{"committedDate":"2026-12-20T10:00:00Z"}},{"name":"main","target":{"committedDate":"2026-12-01T10:00:00Z"}},{"name":"newest","target":{"committedDate":"2026-12-23T10:00:00Z"}}]}}}}
                """)
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeGitHub.self]
        store = Store(environment: ["MERGROVE_PINS": "a/b"], client: GitHubClient(token: "test", config: config))
    }
    func rowClicked(_ y: Double) async throws -> (name: String, isMain: Bool)? {
        _ = NSApplication.shared
        var chosen: (String, Bool)?
        let window = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 400, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        window.contentView = NSHostingView(rootView: BranchList(repo: "a/b", current: "main") { chosen = ($0, $1) }.environment(store).frame(width: 400, height: 400, alignment: .topLeading))
        window.orderBack(nil)
        try await Task.sleep(for: .seconds(0.8))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: 120, y: 400 - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!)
            try await Task.sleep(for: .seconds(0.06))
        }
        try await Task.sleep(for: .seconds(0.2))
        return chosen
    }

    @Test func theListStartsWithTheDefaultBranch() async throws {
        #expect(try #require(try await rowClicked(21)) == ("main", true))
        #expect(try #require(try await rowClicked(53)) == ("newest", false))
        #expect(try #require(try await rowClicked(85)) == ("feature/x", false))
    }
    @Test func bigRepositoriesAreSearchedOnGitHub() async throws {
        let some = try await store.branches("a/big")
        #expect(!some.isComplete && some.total == 900)
        _ = try await store.github().branches("a/big", search: "rel")
        #expect(FakeGitHub.sent.last?.body.contains(#""q":"rel""#) == true)
    }
    @Test func linksFindWhereTheBranchEnds() async throws {
        #expect(try await store.github().place("a/b", "x/docs/a.md", ref: "feature", main: "main") == ("feature/x", "docs/a.md"))
        #expect(try await store.github().place("a/b", "x", ref: "feature", main: "main") == ("feature/x", ""))
        #expect(try await store.github().place("a/b", "docs/a.md", ref: "newest", main: "main") == ("newest", "docs/a.md"))
        let asked = FakeGitHub.sent.count
        #expect(try await store.github().place("a/b", "docs/a.md", ref: "HEAD", main: "main") == ("HEAD", "docs/a.md"))
        #expect(try await store.github().place("a/b", "a.md", ref: String(repeating: "a1", count: 20), main: "main").path == "a.md")
        #expect(FakeGitHub.sent.count == asked)
    }
    @Test func aBranchHasItsOwnReadme() async throws {
        #expect(try await store.github().readme("a/b", ref: "feature/x") == "# From the branch")
        await #expect(throws: GitHubError.refused("There is no readme here. The files are under Code.")) { try await store.github().readme("a/b", ref: "bare") }
    }
    @Test func theOpenPageFollowsItsTabsAndBranches() {
        store.open(.repo("a/b")); store.moved(to: .repo("a/b", .code, ref: "feature/x"))
        #expect(store.path == [.repo("a/b", .code, ref: "feature/x")])
        store.moved(to: .repo("c/d")); #expect(store.path == [.repo("a/b", .code, ref: "feature/x")])
    }
} }
