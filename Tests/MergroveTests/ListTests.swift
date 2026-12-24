import AppKit
import SwiftUI
import Testing
@testable import Mergrove

/// Lists that are longer than one answer from GitHub.
extension OneAtATime { @MainActor @Suite(.serialized) struct ListTests {
    let store: Store
    init() {
        FakeGitHub.sent = []; FakeGitHub.answer = (200, "{}"); FakeGitHub.route = nil; FakeGitHub.headers = [:]
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeGitHub.self]
        store = Store(environment: ["MERGROVE_PINS": "a/b"], client: GitHubClient(token: "test", config: config))
    }
    nonisolated static func item(_ number: Int) -> String {
        #"{"number":\#(number),"title":"Number \#(number)","state":"OPEN","isDraft":false,"createdAt":"2026-12-24T10:00:00Z","updatedAt":"2026-12-24T10:00:00Z","repository":{"nameWithOwner":"a/b"},"author":null,"comments":{"totalCount":0}}"#
    }
    /// Three in all. Number 2 moves to the second page between the two questions.
    nonisolated static func list(_ kind: String, _ body: String) -> (code: Int, body: String) {
        let second = body.contains(#""c":"two""#)
        return (200, #"{"data":{"repository":{"\#(kind)":{"totalCount":3,"pageInfo":{"hasNextPage":\#(!second),"endCursor":"two"},"nodes":[\#((second ? [2, 3] : [1, 2]).map(item).joined(separator: ","))]}}}}"#)
    }
    func press(_ title: String, in window: NSWindow?) async throws {
        func find(_ view: NSView?) -> NSButton? {
            guard let view else { return nil }
            if let button = view as? NSButton, button.title == title { return button }
            return view.subviews.lazy.compactMap(find).first
        }
        try #require(find(window?.contentView), "no button called \(title)").performClick(nil)
    }
    func until(_ done: () -> Bool) async throws { for _ in 0..<50 where !done() { try await Task.sleep(for: .seconds(0.1)) }; #expect(done()) }
    func show(_ view: some View, height: Double = 560) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 900, height: height), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.environment(store).frame(width: 900, height: height))
        window.orderBack(nil)
        return window
    }

    @Test func pullRequestsAndIssues() async throws {
        FakeGitHub.route = { _, body, _ in Self.list(body.contains("PullRequestState") ? "pullRequests" : "issues", body) }
        let start = try await store.github().pulls("a/b", open: true)
        #expect(start.items.map(\.number) == [1, 2] && start.total == 3 && start.hasMore && FakeGitHub.sent.count == 1)
        let whole = try await store.github().pulls("a/b", open: true, count: 3)
        #expect(whole.items.map(\.number) == [1, 2, 3] && !whole.hasMore && FakeGitHub.sent.count == 3)
        let issues = try await store.github().issues("a/b", open: false, count: 52)
        #expect(issues.items.map(\.number) == [1, 2, 3] && !issues.hasMore)
    }
    @Test func showMoreStaysAfterARefresh() async throws {
        FakeGitHub.route = { _, body, _ in Self.list("pullRequests", body) }
        func rows() -> Int { store.known("pulls/a/b/true") }
        let window = show(RepoPage(id: "a/b", tab: .pulls)); defer { window.close() }
        try await until { rows() == 2 }
        try await Task.sleep(for: .seconds(0.5))
        // Under the two rows.
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: 200, y: 560 - 256), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            try await Task.sleep(for: .seconds(0.05))
        }
        try await until { rows() == 3 }
        let sent = FakeGitHub.sent.count
        store.refresh()
        try await until { FakeGitHub.sent.count == sent + 2 }
        #expect(rows() == 3)
    }
    // Not tied to the main thread, because the stand-in answers on another one.
    nonisolated static func run(_ id: Int) -> String { #"{"id":\#(id),"workflow_id":1,"run_number":\#(id),"status":"completed","conclusion":"failure","created_at":"2026-12-24T10:00:00Z","updated_at":"2026-12-24T10:02:00Z"}"# }
    nonisolated static func actions(_ line: String) -> (code: Int, body: String) {
        let second = line.contains("page=2")
        if line.contains("/jobs") {
            let jobs = (second ? 101...130 : 1...100).map { #"{"id":\#($0),"name":"Job \#($0)","status":"completed","conclusion":"\#($0 == 130 ? "failure" : "success")"}"# }
            return (200, #"{"total_count":130,"jobs":[\#(jobs.joined(separator: ","))]}"#)
        }
        if line.contains("/artifacts") { return (200, #"{"artifacts":[]}"#) }
        if line.hasSuffix("/runs/7") { return (200, run(7)) }
        return (200, #"{"total_count":45,"workflow_runs":[\#((second ? 41...45 : 1...40).map(run).joined(separator: ","))]}"#)
    }
    @Test func runsAndJobs() async throws {
        FakeGitHub.route = { line, _, _ in Self.actions(line) }
        let start = try await store.github().runs("a/b"), whole = try await store.github().runs("a/b", count: 80)
        #expect(start.count == 40 && start.hasMore && start.total == 45)
        #expect(whole.count == 45 && !whole.hasMore)
        // The job that failed is the last of 130.
        let run = try await store.github().run("a/b", 7)
        #expect(run.jobs.count == 130 && run.culprit == "Job 130")
    }

    /// A pull request with 150 comments and 81 checks, the last of which failed.
    nonisolated static func long(_ body: String) -> (code: Int, body: String) {
        func comments(_ numbers: ClosedRange<Int>, before: Bool) -> String {
            let all = numbers.map { #"{"id":"c\#($0)","body":"Comment \#($0)","createdAt":"2026-12-24T\#(10 + $0 / 60):\#($0 % 60 < 10 ? "0" : "")\#($0 % 60):00Z","author":null}"# }
            return #"{"totalCount":150,"pageInfo":{"hasPreviousPage":\#(before),"startCursor":"older"},"nodes":[\#(all.joined(separator: ","))]}"#
        }
        func checks(_ numbers: ClosedRange<Int>, more: Bool) -> String {
            let all = numbers.map { #"{"databaseId":\#($0),"name":"Check \#($0)","status":"COMPLETED","conclusion":"\#($0 == 81 ? "FAILURE" : "SUCCESS")"}"# }
            return #"{"contexts":{"pageInfo":{"hasNextPage":\#(more),"endCursor":"rest"},"nodes":[\#(all.joined(separator: ","))]}}"#
        }
        if body.contains(#""c":"older""#) { return (200, #"{"data":{"repository":{"issueOrPullRequest":{"comments":\#(comments(1...50, before: false))}}}}"#) }
        if body.contains(#""c":"rest""#) { return (200, #"{"data":{"repository":{"object":{"statusCheckRollup":\#(checks(81...81, more: false))}}}}"#) }
        return (200, """
            {"data":{"repository":{"viewerPermission":"WRITE","mergeCommitAllowed":true,"squashMergeAllowed":true,"rebaseMergeAllowed":true,"issueOrPullRequest":{"__typename":"PullRequest","number":12,
            "title":"Long","body":"Text","state":"OPEN","createdAt":"2026-12-24T09:00:00Z","baseRefName":"main","headRefOid":"abc","mergeStateStatus":"UNSTABLE","timelineItems":{"pageInfo":{"hasPreviousPage":true},"nodes":[]},
            "reviewThreads":{"totalCount":90,"nodes":[{"id":"t","isResolved":false,"path":"a.swift","comments":{"totalCount":23,"nodes":[{"id":"r","body":"Why?","createdAt":"2026-12-24T09:30:00Z"}]}}]},
            "comments":\(comments(51...150, before: true)),"commits":{"nodes":[{"commit":{"statusCheckRollup":\(checks(1...80, more: true))}}]}}}}}
            """)
    }
    @Test func aLongConversation() async throws {
        FakeGitHub.route = { _, body, _ in Self.long(body) }
        let start = try await store.github().thread("a/b", 12)
        #expect(start.shownComments == 100 && start.commentCount == 150 && start.hasEarlierComments)
        #expect(start.hidden == "Only the newest 1 of 90 discussions about code and 0 other events are shown")
        #expect(start.remarks.first?.hiddenReplies == 22)
        let whole = try await store.github().thread("a/b", 12, comments: 200)
        #expect(whole.shownComments == 150 && !whole.hasEarlierComments && whole.remarks.contains { $0.body == "Comment 1" })
    }
    @Test func aMergeCountsEveryCheck() async throws {
        FakeGitHub.route = { _, body, _ in Self.long(body) }
        let thread = try await store.github().thread("a/b", 12)
        #expect(thread.checks.count == 81 && thread.checks.first?.phase == .failed)
        let window = show(ThreadActions(thread: thread), height: 200); defer { window.close() }
        try await Task.sleep(for: .seconds(0.4))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: 450, y: 100), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            try await Task.sleep(for: .seconds(0.05))
        }
        try await until { window.attachedSheet != nil }
        func words(_ view: NSView?) -> [String] { view.map { ($0 as? NSTextField).map { [$0.stringValue] } ?? $0.subviews.flatMap(words) } ?? [] }
        #expect(words(window.attachedSheet?.contentView).contains { $0.contains("1 check failed.") })
        try await press("Cancel", in: window.attachedSheet)
    }
} }
