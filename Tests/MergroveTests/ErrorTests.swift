import Foundation
import Testing
@testable import Mergrove

/// What the app says when GitHub doesn't give an answer.
extension OneAtATime { @MainActor @Suite(.serialized) struct ErrorTests {
    let store: Store, client: GitHubClient
    init() {
        FakeGitHub.sent = []; FakeGitHub.answer = (200, "{}"); FakeGitHub.route = nil; FakeGitHub.headers = [:]
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeGitHub.self]
        client = GitHubClient(token: "test", config: config)
        store = Store(environment: ["MERGROVE_PINS": "a/b"], client: client)
    }
    func error(_ body: String, code: Int = 200, _ work: () async throws -> Void) async -> GitHubError? {
        FakeGitHub.answer = (code, body)
        do { try await work(); return nil } catch { return error as? GitHubError }
    }
    func ask() async throws { let _: API.Home = try await client.query(API.home) }
    func get() async throws { let _: API.Runs = try await client.get("repos/a/b/actions/runs") }

    // GitHub sends 200 here as well, which used to come out as "GitHub answered with error 200".
    @Test func theLimitIsUsedUp() async {
        defer { FakeGitHub.headers = [:] }
        let reset = Date(timeIntervalSince1970: 1_900_000_000)
        let body = #"{"errors":[{"type":"RATE_LIMITED","message":"API rate limit exceeded for user ID 1."}]}"#
        FakeGitHub.headers = ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1900000000"]
        #expect(await error(body, ask) == .limited(reset))
        #expect(await error("{}", code: 403, get) == .limited(reset))
        FakeGitHub.headers = ["Retry-After": "90"]
        #expect(await wait(error(body, ask)) == 90)
        #expect(await wait(error("{}", code: 403, get)) == 90)
        // Too many questions at once, without a word on how long to wait: a minute, says GitHub.
        FakeGitHub.headers = [:]
        let busy = #"{"message":"You have exceeded a secondary rate limit."}"#
        #expect(await wait(error(body, ask)) == 60)
        #expect(await wait(error(busy, code: 403, get)) == 60)
        #expect(await wait(error("", code: 429, get)) == 60)
    }
    func wait(_ error: GitHubError?) -> Int? { if case .limited(let until) = error { Int(until.timeIntervalSinceNow.rounded()) } else { nil } }

    /// After this no more questions are sent, so there is no second failure to wait for.
    @Test func theLimitIsMentionedAtOnce() async throws {
        defer { FakeGitHub.headers = [:] }
        FakeGitHub.headers = ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1900000000"]
        FakeGitHub.answer = (403, "{}")
        let work = Task { await store.start() }; defer { work.cancel() }
        for _ in 0..<30 where store.problem == nil { try await Task.sleep(for: .seconds(0.1)) }
        #expect(store.problem == .limited(Date(timeIntervalSince1970: 1_900_000_000)))
    }
    @Test func whatIsMissing() async {
        let gone = #"{"data":{"repository":null},"errors":[{"type":"NOT_FOUND","path":["repository"],"message":"Could not resolve to a Repository with the name 'a/b'."}]}"#
        #expect(await error(gone) { _ = try await store.github().thread("a/b", 1) } == .server(404))
        // These said there were no pull requests and issues.
        #expect(await error(gone) { _ = try await store.github().pulls("a/b", open: true) } == .server(404))
        #expect(await error(gone) { _ = try await store.github().issues("a/b", open: true) } == .server(404))
        #expect(await error(#"{"data":null,"errors":[{"type":"NOT_FOUND","message":"No"}]}"#, ask) == .server(404))
        #expect(await error(#"{"data":null,"errors":[{"type":"FORBIDDEN","message":"Protected by SAML"}]}"#, ask) == .refused("GitHub said no: Protected by SAML"))
    }
    @Test func whatCannotBeRead() async {
        // The sign-in page of a hotel's network, for instance.
        #expect(await error("<html>Welcome</html>", ask) == .unreadable)
        #expect(await error("<html>Welcome</html>", get) == .unreadable)
        #expect(await error("{}", ask) == .unreadable)
        #expect(await error(#"{"data":null,"errors":[{"message":"Something went wrong while executing your query."}]}"#, ask) == .busy)
    }
    /// One pinned repository that is gone must not take the others with it.
    @Test func whatIsPartlyMissing() async throws {
        FakeGitHub.answer = (200, #"{"data":{"r0":null,"r1":{"nameWithOwner":"a/b","isPrivate":false}},"errors":[{"type":"NOT_FOUND","message":"No"}]}"#)
        let found: [String: API.Node?] = try await client.query(API.details(["a/gone", "a/b"]).0)
        #expect(found["r1"]??.nameWithOwner == "a/b" && found.count == 2)
    }
    @Test func wordsAreClear() {
        #expect(GitHubError.server(503).message == "GitHub is having trouble (error 503)")
        let all: [GitHubError] = [.unreadable, .busy, .server(403), .server(503), .limited(.now), .offline]
        #expect(all.allSatisfy { !$0.message.contains("200") && !$0.message.hasSuffix(".") })
        #expect(GitHubError.unreadable.mayPass && GitHubError.busy.mayPass && !GitHubError.server(403).mayPass)
        // Rounded up, so it never names a minute that is already here.
        let until = Calendar.current.date(from: DateComponents(year: 2030, month: 1, day: 1, hour: 15, minute: 4, second: 20))!
        #expect(GitHubError.limited(until).message.contains(Calendar.current.date(bySettingHour: 15, minute: 5, second: 0, of: until)!.formatted(date: .omitted, time: .shortened)))
    }
} }
