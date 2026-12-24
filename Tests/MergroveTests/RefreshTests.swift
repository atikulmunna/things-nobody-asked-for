import AppKit
import SwiftUI
import Testing
@testable import Mergrove

/// What is on screen stays up to date: when you refresh (⌘R), by itself, and after GitHub couldn't be reached.
extension OneAtATime { @MainActor @Suite(.serialized) struct RefreshTests {
    let store: Store
    init() {
        FakeGitHub.sent = []; FakeGitHub.answer = (200, "{}"); FakeGitHub.route = nil
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeGitHub.self]
        store = Store(environment: ["MERGROVE_PINS": "a/b"], client: GitHubClient(token: "test", config: config))
    }
    func until(_ done: () -> Bool) async throws { for _ in 0..<50 where !done() { try await Task.sleep(for: .seconds(0.1)) }; #expect(done()) }

    func show(_ view: some View) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 900, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.environment(store).frame(width: 900, height: 560))
        window.orderBack(nil)
        return window
    }

    func thread(_ title: String) -> String {
        """
        {"data":{"repository":{"viewerPermission":"READ","mergeCommitAllowed":true,"squashMergeAllowed":true,"rebaseMergeAllowed":true,"issueOrPullRequest":{"__typename":"PullRequest","number":12,
        "title":"\(title)","body":"","state":"OPEN","createdAt":"2026-12-24T10:00:00Z","timelineItems":{"nodes":[]},"comments":{"nodes":[]}}}}}
        """
    }
    @Test func anOpenPullRequest() async throws {
        func shown() -> String? { (store.kept["thread/a/b/12"] as? ThreadDetail)?.title }
        FakeGitHub.answer = (200, thread("Before"))
        let window = show(ThreadPage(repo: "a/b", number: 12)); defer { window.close() }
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

    // MARK: By itself

    /// Answers everything about run 7 of a/b. Without a status, GitHub can't be reached.
    func answerRun(_ status: String?) {
        guard let status else { FakeGitHub.route = { _, _, _ in nil }; return }
        FakeGitHub.route = { line, _, _ in
            if line.contains("/jobs") { return (200, #"{"jobs":[]}"#) }
            if line.contains("/artifacts") { return (200, #"{"artifacts":[]}"#) }
            if line.hasSuffix("/runs/7") {
                return (200, #"{"id":7,"workflow_id":1,"run_number":7,"name":"Tests","head_branch":"main","status":"\#(status)","conclusion":\#(status == "completed" ? "\"success\"" : "null"),"created_at":"2026-12-24T10:00:00Z","updated_at":"2026-12-24T10:02:00Z"}"#)
            }
            return line.contains("actions") ? (200, #"{"workflow_runs":[]}"#) : (200, #"{"data":{}}"#)
        }
    }
    var phase: Phase? { (store.kept["run/a/b/7"] as? Run)?.phase }
    func asked(_ end: String) -> Int { FakeGitHub.sent.count { $0.line.hasSuffix(end) } }

    @Test func aLivePageRecovers() async throws {
        store.pace = 0.02
        answerRun("in_progress")
        let window = show(RunPage(repo: "a/b", id: 7)); defer { window.close() }
        try await until { phase == .running }
        answerRun(nil)
        try await until { store.problem == .offline }
        // What it knew stays on screen meanwhile.
        #expect(phase == .running)
        answerRun("completed")
        try await until { phase == .passed && store.problem == nil }
        // A finished run doesn't change, so it isn't asked for again.
        let count = asked("/runs/7")
        try await Task.sleep(for: .seconds(0.4))
        #expect(asked("/runs/7") == count)
    }
    @Test func aPageThatNeverLoadedKeepsTrying() async throws {
        store.pace = 0.02
        answerRun(nil)
        let window = show(RunPage(repo: "a/b", id: 7)); defer { window.close() }
        try await until { asked("/runs/7") > 2 }
        answerRun("completed")
        try await until { phase == .passed }
    }
    @Test func whatIsGoneIsNotAskedForAgain() async throws {
        store.pace = 0.02
        FakeGitHub.answer = (404, "{}")
        let window = show(RunPage(repo: "a/b", id: 7)); defer { window.close() }
        try await Task.sleep(for: .seconds(0.8))
        #expect(asked("/runs/7") == 1)
    }
    @Test func aCoveredPageWaits() async throws {
        store.pace = 0.02
        answerRun("in_progress")
        store.open(.run("a/b", 7))
        let window = show(MainView()); defer { window.close() }
        try await until { asked("/runs/7") > 2 }
        store.open(.release("a/b", 1))
        try await Task.sleep(for: .seconds(0.4))
        let count = asked("/runs/7")
        try await Task.sleep(for: .seconds(0.6))
        #expect(asked("/runs/7") == count)
        store.back()
        try await until { asked("/runs/7") > count }
    }
    /// The cards' workflow runs come in fine, which used to hide that the inbox didn't.
    @Test func oneGoodAnswerDoesNotHideAnotherFailure() async throws {
        store.pace = 0.02
        FakeGitHub.route = { line, _, _ in line.contains("actions/runs") ? (200, #"{"workflow_runs":[]}"#) : line.contains("graphql") ? (200, #"{"data":{}}"#) : (502, "") }
        let work = Task { await store.start() }; defer { work.cancel() }
        try await until { store.problem == .server(502) }
        for _ in 0..<25 { try await Task.sleep(for: .seconds(0.1)); #expect(store.problem == .server(502)) }
        FakeGitHub.route = { line, body, _ in
            if line.contains("/notifications") { return (200, "[]") }
            if body.contains("review-requested") { return (200, #"{"data":{"mine":{"nodes":[]},"review":{"nodes":[]},"assigned":{"nodes":[]}}}"#) }
            return line.contains("actions/runs") ? (200, #"{"workflow_runs":[]}"#) : (200, #"{"data":{}}"#)
        }
        try await until { store.problem == nil }
    }
} }
