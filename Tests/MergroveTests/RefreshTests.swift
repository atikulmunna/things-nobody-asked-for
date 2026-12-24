import AppKit
import SwiftUI
import Testing
@testable import Mergrove

/// Refreshing (⌘R) asks GitHub again for what is on screen.
extension OneAtATime { @MainActor @Suite(.serialized) struct RefreshTests {
    let store: Store
    init() {
        FakeGitHub.sent = []; FakeGitHub.answer = (200, "{}"); FakeGitHub.route = nil
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeGitHub.self]
        store = Store(environment: ["MERGROVE_PINS": "a/b"], client: GitHubClient(token: "test", config: config))
    }
    func until(_ done: () -> Bool) async throws { for _ in 0..<50 where !done() { try await Task.sleep(for: .seconds(0.1)) }; #expect(done()) }

    func thread(_ title: String) -> String {
        """
        {"data":{"repository":{"viewerPermission":"READ","mergeCommitAllowed":true,"squashMergeAllowed":true,"rebaseMergeAllowed":true,"issueOrPullRequest":{"__typename":"PullRequest","number":12,
        "title":"\(title)","body":"","state":"OPEN","createdAt":"2026-12-24T10:00:00Z","timelineItems":{"nodes":[]},"comments":{"nodes":[]}}}}}
        """
    }
    @Test func anOpenPullRequest() async throws {
        func shown() -> String? { (store.kept["thread/a/b/12"] as? ThreadDetail)?.title }
        FakeGitHub.answer = (200, thread("Before"))
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 800, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        window.contentView = NSHostingView(rootView: ThreadPage(repo: "a/b", number: 12).environment(store).frame(width: 800, height: 500))
        window.orderBack(nil)
        try await until { shown() == "Before" }
        // Nothing about this pull request changes by itself, so it is asked for only once.
        try await Task.sleep(for: .seconds(0.5))
        #expect(FakeGitHub.sent.count == 1)

        FakeGitHub.answer = (200, thread("After"))
        store.refresh()
        try await until { shown() == "After" }
        #expect(FakeGitHub.sent.count == 2)
    }

    @Test func theInbox() async throws {
        func answer(_ titles: [String]) {
            let items = titles.map { #"{"id":"\#($0)","reason":"mention","updated_at":"2026-12-24T10:00:00Z","subject":{"title":"\#($0)","url":null,"type":"Issue"},"repository":{"full_name":"a/b"}}"# }
            FakeGitHub.route = { line, body, _ in
                if line.contains("/notifications") { return (200, "[\(items.joined(separator: ","))]") }
                if body.contains("review-requested") { return (200, #"{"data":{"mine":{"nodes":[]},"review":{"nodes":[]},"assigned":{"nodes":[]}}}"#) }
                return line.contains("actions/runs") ? (200, #"{"workflow_runs":[]}"#) : (200, #"{"data":{}}"#)
            }
        }
        answer(["One"])
        let work = Task { await store.start() }; defer { work.cancel() }
        try await until { store.inbox.map(\.title) == ["One"] }
        // The next look by itself is a minute away.
        answer(["One", "Two"])
        store.refresh()
        try await until { store.inbox.map(\.title) == ["One", "Two"] }
    }
} }
