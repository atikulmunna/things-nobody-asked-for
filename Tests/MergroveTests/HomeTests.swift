import Foundation
import Testing
@testable import Mergrove

/// The lists on Home, filled by answers from the stand-in for GitHub.
extension OneAtATime { @MainActor @Suite(.serialized) struct HomeTests {
    let store: Store
    init() {
        FakeGitHub.sent = []; FakeGitHub.answer = (200, "{}"); FakeGitHub.route = nil; FakeGitHub.headers = [:]
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeGitHub.self]
        store = Store(environment: ["MERGROVE_PINS": "me/pinned"], client: GitHubClient(token: "test", config: config))
        store.togglePin("me/pinned")
    }
    func until(_ done: () -> Bool) async throws { for _ in 0..<60 where !done() { try await Task.sleep(for: .seconds(0.1)) }; #expect(done()) }

    // Not tied to the main thread, because the stand-in answers on another one.
    nonisolated static func repo(_ id: String, hour: Int?) -> String {
        #"{"nameWithOwner":"\#(id)","isPrivate":false,"pushedAt":\#(hour.map { "\"2026-12-24T\($0):00:00Z\"" } ?? "null")}"#
    }
    /// As many as were asked for, of `total`.
    nonisolated static func search(_ total: Int, _ asked: Int) -> String {
        #"{"totalCount":\#(total),"pageInfo":{"hasNextPage":\#(total > asked)},"nodes":[\#((0..<min(total, asked)).map { ListTests.item($0 + 1) }.joined(separator: ","))]}"#
    }
    nonisolated static func answer(mine: Int, assigned: Int, _ line: String, _ body: String) -> (code: Int, body: String) {
        if line.contains("/notifications") { return (200, "[]") }
        if body.contains("review-requested") {
            func asked(_ name: String) -> Int { [12, 50, 100].first { body.contains("\"\(name)\":\($0)") } ?? 0 }
            return (200, #"{"data":{"mine":\#(search(mine, asked("mine"))),"review":\#(search(0, 1)),"assigned":\#(search(assigned, asked("waiting")))}}"#)
        }
        guard body.contains("RepositoryAffiliation") else { return line.contains("actions/runs") ? (200, #"{"workflow_runs":[]}"#) : (200, #"{"data":{}}"#) }
        let repos = body.contains("OWNER") ? [repo("me/pinned", hour: 20), repo("me/new", hour: 19), repo("me/older", hour: 15), repo("me/empty", hour: nil)]
            : [repo("team/busy", hour: 18), repo("team/b", hour: 14), repo("team/c", hour: 13), repo("team/d", hour: 12)]
        return (200, #"{"data":{"viewer":{"login":"me","pinnedItems":{"nodes":[]},"repositories":{"nodes":[\#(repos.joined(separator: ","))],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}"#)
    }

    @Test func whatWasPushedLastFillsAQuietHome() async throws {
        FakeGitHub.route = { line, body, _ in Self.answer(mine: 0, assigned: 0, line, body) }
        let work = Task { await store.start() }; defer { work.cancel() }
        store.refresh()
        try await until { store.listsLoaded && !store.recent.isEmpty }
        #expect(store.mine.items.isEmpty && !store.mine.hasMore)
        // Yours and other people's together, five at most, without the pinned one and the one nobody pushed to.
        #expect(store.recent.map(\.id) == ["me/new", "team/busy", "me/older", "team/b", "team/c"])
        store.togglePin("me/new")
        #expect(store.recent.map(\.id) == ["team/busy", "me/older", "team/b", "team/c", "team/d"])
    }

    @Test func longListsSaySoAndGrow() async throws {
        FakeGitHub.route = { line, body, _ in Self.answer(mine: 130, assigned: 14, line, body) }
        let work = Task { await store.start() }; defer { work.cancel() }
        try await until { store.mine.count == 12 && store.waiting.count == 12 }
        #expect(store.mine.total == 130 && store.mine.hasMore && store.waiting.total == 14 && store.waiting.hasMore)
        // One list grows, the other stays as it is.
        store.showMore(\.mine)
        #expect(store.homeSize != store.homeLoaded)
        try await until { store.mine.count == 50 }
        #expect(store.homeSize == store.homeLoaded && store.waiting.count == 12)
        store.showMore(\.waiting)
        try await until { store.waiting.count == 14 }
        #expect(!store.waiting.hasMore)
        // GitHub gives no more than a hundred.
        store.showMore(\.mine)
        try await until { store.mine.count == 100 }
        #expect(store.homeLoaded.mine == HomeSize.most && store.mine.hasMore)
    }

    @Test func aMergedOneLeavesTheList() {
        var list = Listing<ThreadSummary>()
        let mine = DemoFeed.mine(.now)
        list.add(mine, total: 90)
        list.remove("northwind/ledger#97"); list.remove("northwind/ledger#1")
        #expect(list.items == mine.filter { $0.number != 97 } && list.count == mine.count - 1 && list.total == 89)
    }

    @Test func theSampleIsInOrder() {
        let dates = DemoFeed.inbox(.now).map(\.date)
        #expect(dates == dates.sorted(by: >))
    }
} }
