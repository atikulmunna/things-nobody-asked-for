import Foundation
import Testing
@testable import Mergrove

/// What is on screen first after opening the app, and what may come later.
extension OneAtATime { @MainActor @Suite(.serialized) final class StartTests {
    nonisolated private static let name = "dev.local.Mergrove.tests.start"
    private let defaults: UserDefaults, store: Store
    private var work: Task<Void, Never>?

    init() throws {
        FakeGitHub.sent = []; FakeGitHub.answer = (200, "{}"); FakeGitHub.route = nil; FakeGitHub.headers = [:]
        defaults = try #require(UserDefaults(suiteName: Self.name)); defaults.removePersistentDomain(forName: Self.name)
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [FakeGitHub.self]
        // `echo` stands in for GitHub's tool: what it prints is the login.
        store = Store(environment: ["MERGROVE_GH": "/bin/echo"], defaults: defaults, network: config, keychain: Keychain(service: Self.name))
    }
    deinit { work?.cancel(); UserDefaults.standard.removePersistentDomain(forName: Self.name) }
    private func until(_ done: () -> Bool) async throws { for _ in 0..<60 where !done() { try await Task.sleep(for: .seconds(0.1)) }; #expect(done()) }

    nonisolated private static func repo(_ id: String, branch: Bool = true) -> String {
        #"{"nameWithOwner":"\#(id)","isPrivate":true,"stargazerCount":7,"pushedAt":"2026-12-24T10:00:00Z"\#(branch ? #","defaultBranchRef":{"name":"trunk"}"# : "")}"#
    }
    nonisolated private static func run(_ id: Int, _ workflow: Int, _ branch: String, _ conclusion: String) -> String {
        #"{"id":\#(id),"name":"Tests","display_title":"t","run_number":1,"run_attempt":1,"status":"completed","conclusion":"\#(conclusion)","head_branch":"\#(branch)","head_sha":"a","event":"push","workflow_id":\#(workflow),"created_at":"\#(Date.now.ISO8601Format())","updated_at":"\#(Date.now.ISO8601Format())","run_started_at":"\#(Date.now.ISO8601Format())","html_url":"https://github.com"}"#
    }
    /// GitHub for `login`, with or without the answer about all repositories.
    nonisolated private static func gitHub(_ login: String, list: Bool) -> @Sendable (String, String, String?) -> (code: Int, body: String)? {
        { line, body, _ in
            if line.contains("/notifications") { return (200, "[]") }
            if line.contains("actions/runs?") { return (200, "{\"workflow_runs\":[\(run(2, 20, "nightly", "success")),\(run(1, 10, "trunk", "failure"))]}") }
            if line.contains("/jobs") { return (200, #"{"jobs":[]}"#) }
            if body.contains("RepositoryAffiliation") {
                return list ? (200, #"{"data":{"viewer":{"login":"\#(login)","pinnedItems":{"nodes":[]},"repositories":{"nodes":[\#(body.contains("OWNER") ? repo("\(login)/app", branch: false) : repo("team/tool", branch: false))],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}"#) : nil
            }
            if body.contains("viewer{login}") {
                let first = ["me/app", "other/app", "team/tool"].first { let parts = $0.split(separator: "/"); return body.contains("\"o0\":\"\(parts[0])\"") && body.contains("\"n0\":\"\(parts[1])\"") }
                return (200, #"{"data":{"viewer":{"login":"\#(login)"},"r0":\#(first.map { repo($0) } ?? "null"),"r1":null}}"#)
            }
            return (200, #"{"data":{}}"#)
        }
    }

    @Test func homeOpensWithoutTheLongList() async throws {
        defaults.set(["me/app", "me/gone"], forKey: "pins"); defaults.set("me", forKey: "account")
        FakeGitHub.route = Self.gitHub("me", list: false)
        work = Task { await store.start() }
        try await until { store.ready }
        #expect(store.pinned == ["me/app", "me/gone"] && store.account.name == "me" && !store.reposLoaded && store.list.isEmpty)
        // What a pin needs is there already: the lock, and the branch that says which run matters.
        #expect(store.repos["me/app"]?.isPrivate == true && store.repos["me/app"]?.defaultBranch == "trunk" && store.repos["me/app"]?.stars == 7)
        #expect(store.kind("me/app") == .yours && store.kind("me/other") == .yours && store.kind("team/tool") == .theirs)
        try await until { store.repos["me/app"]?.run != nil }
        #expect(store.repos["me/app"]?.run?.id == 1)
        // The list comes when it can, and doesn't take away what the pins know.
        FakeGitHub.route = Self.gitHub("me", list: true)
        store.refresh()
        try await until { store.reposLoaded }
        #expect(store.list.map(\.id) == ["me/app"] && store.sharedOrder == ["team/tool"] && store.pinned == ["me/app", "me/gone"] && store.repos["me/app"]?.defaultBranch == "trunk")
        // One that is pinned now is asked for its main branch first.
        store.togglePin("team/tool")
        try await until { store.repos["team/tool"]?.run != nil }
        #expect(store.repos["team/tool"]?.run?.id == 1)
    }
    @Test func someoneElseNeverSeesYourPins() async throws {
        defaults.set(["me/app"], forKey: "pins"); defaults.set("me", forKey: "account")
        FakeGitHub.route = Self.gitHub("other", list: true)
        work = Task { await store.start() }
        try await until { store.ready }
        #expect(store.account.name == "other" && store.pinned == ["other/app"] && store.reposLoaded)
        #expect(defaults.stringArray(forKey: "pins of me") == ["me/app"] && store.repos["me/app"] == nil)
    }
    @Test func theFirstTimeWaitsForSomethingToPin() async throws {
        FakeGitHub.route = Self.gitHub("me", list: true)
        work = Task { await store.start() }
        try await until { store.ready }
        #expect(store.reposLoaded && store.pinned == ["me/app"])
    }
    @Test func withoutPinsOnlyYourNameIsAsked() throws {
        #expect(API.opening([]).0 == "{viewer{login}}")
        let (text, variables) = API.opening(["a/b"])
        #expect(text.contains("viewer{login} r0:repository(owner:$o0,name:$n0)") && text.contains("defaultBranchRef{name}") && variables.count == 2 && !API.viewer.contains("defaultBranchRef"))
    }
} }
