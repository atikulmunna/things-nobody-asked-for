import Foundation
import Testing
@testable import Mergrove

/// Notes what happens in callbacks that can come from anywhere.
private actor Notes<T: Sendable> { var all: [T] = []; func add(_ one: T) { all.append(one) } }
private final class Saved: @unchecked Sendable { var logins: [Login] = [] }

extension OneAtATime { @MainActor @Suite(.serialized) struct SignInTests {
    let network: URLSessionConfiguration
    let gitHub: GitHubSignIn
    init() {
        FakeGitHub.sent = []; FakeGitHub.answer = (200, "{}"); FakeGitHub.route = nil
        network = .ephemeral
        network.protocolClasses = [FakeGitHub.self]
        gitHub = GitHubSignIn(app: "app-id", network: network)
    }
    let code = GitHubSignIn.Code(deviceCode: "device", userCode: "ABCD-1234", expiresIn: 60, interval: 5)
    static let list = #"{"data":{"viewer":{"login":"someone","pinnedItems":{"nodes":[]},"repositories":{"nodes":[],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}"#

    @Test func asksForACode() async throws {
        FakeGitHub.answer = (200, #"{"device_code":"device","user_code":"ABCD-1234","verification_uri":"https://evil.example","expires_in":60,"interval":5}"#)
        #expect(try await gitHub.code() == code)
        let sent = FakeGitHub.sent[0]
        #expect(sent.line == "POST https://github.com/login/device/code" && sent.login == nil)
        #expect(sent.body.contains("app-id") && sent.body.contains("repo read:org workflow") && !sent.body.contains("delete_repo"))
        // Wherever an answer points, the app only ever opens GitHub's own page.
        #expect(GitHubSignIn.page.absoluteString == "https://github.com/login/device")
        FakeGitHub.answer = (200, #"{"error":"device_flow_disabled"}"#)
        await #expect(throws: GitHubError.refused("Signing in with a code is switched off for Mergrove on GitHub")) { try await gitHub.code() }
    }
    @Test func waitsAsLongAsGitHubAsks() async throws {
        nonisolated(unsafe) var answers = [#"{"error":"authorization_pending"}"#, #"{"error":"slow_down","interval":12}"#, #"{"access_token":"new","expires_in":28800,"refresh_token":"next"}"#]
        FakeGitHub.route = { _, _, _ in (200, answers.removeFirst()) }
        let pauses = Notes<Double>()
        let login = try await gitHub.approval(of: code) { await pauses.add($0) }
        #expect(await pauses.all == [5, 5, 12])
        #expect(login.token == "new" && login.refresh == "next" && abs(login.expires!.timeIntervalSinceNow - 28800) < 5)
        #expect(FakeGitHub.sent.allSatisfy { $0.line == "POST https://github.com/login/oauth/access_token" && $0.login == nil })
    }
    @Test func saysWhyItDidNotWork() async throws {
        FakeGitHub.answer = (200, #"{"error":"access_denied"}"#)
        await #expect(throws: GitHubError.refused("The request was declined on GitHub")) { try await gitHub.approval(of: code) { _ in } }
        FakeGitHub.sent = []; FakeGitHub.answer = (200, #"{"error":"authorization_pending"}"#)
        await #expect(throws: GitHubError.refused("The code ran out before it was approved")) { try await gitHub.approval(of: code) { _ in } }
        #expect(FakeGitHub.sent.count == 12)
        // Losing the connection for a moment is no reason to give up.
        FakeGitHub.sent = []; FakeGitHub.answer = nil
        await #expect(throws: GitHubError.refused("The code ran out before it was approved")) { try await gitHub.approval(of: code) { _ in } }
        #expect(FakeGitHub.sent.count == 12)
    }

    // Each renewal key works once, so five questions at the same time must share one renewal.
    @Test func renewsALoginOnceBeforeItRunsOut() async throws {
        FakeGitHub.route = { line, _, _ in line.contains("github.com/login") ? (200, #"{"access_token":"new","expires_in":28800,"refresh_token":"next"}"#) : (200, #"{"jobs":[]}"#) }
        let saved = Saved()
        let client = GitHubClient(Logins(Login(token: "old", expires: .now + 60, refresh: "key"), source: .own(gitHub) { saved.logins.append($0) }), config: network)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<5 { group.addTask { let _: API.Jobs = try await client.get("jobs/\(i)") } }
            try await group.waitForAll()
        }
        let renewals = FakeGitHub.sent.filter { $0.line.contains("login/oauth") }
        #expect(renewals.count == 1 && renewals[0].body.contains(#""refresh_token":"key""#) && renewals[0].login == nil)
        #expect(FakeGitHub.sent.filter { $0.line.contains("api.github.com") }.allSatisfy { $0.login == "Bearer new" })
        #expect(saved.logins.map(\.refresh) == ["next"])
    }
    @Test func aRefusedLoginIsRenewedForReadingButChangesAreNeverRepeated() async throws {
        FakeGitHub.route = { line, _, login in
            line.contains("github.com/login") ? (200, #"{"access_token":"new","refresh_token":"next"}"#) : login == "Bearer new" ? (200, #"{"jobs":[]}"#) : (401, "{}")
        }
        let logins = Logins(Login(token: "old", expires: nil, refresh: "key"), source: .own(gitHub) { _ in })
        let client = GitHubClient(logins, config: network)
        await #expect(throws: GitHubError.loginEnded) { try await client.apply(.comment("a/b", 1, "Hello")) }
        #expect(FakeGitHub.sent.count == 1)
        let _: API.Jobs = try await client.get("jobs")
        #expect(FakeGitHub.sent.map(\.login) == ["Bearer old", "Bearer old", nil, "Bearer new"])
    }
    @Test func anEndedLoginSaysSoInsteadOfTryingForever() async throws {
        FakeGitHub.route = { line, _, _ in line.contains("github.com/login") ? (200, #"{"error":"bad_refresh_token"}"#) : (401, "{}") }
        let client = GitHubClient(Logins(Login(token: "old", expires: nil, refresh: "key"), source: .own(gitHub) { _ in }), config: network)
        await #expect(throws: GitHubError.loginEnded) { let _: API.Jobs = try await client.get("jobs") }
        #expect(FakeGitHub.sent.count == 2)
    }
    @Test func aBadConnectionKeepsALoginThatStillWorks() async throws {
        FakeGitHub.answer = nil
        #expect(try await Logins(Login(token: "old", expires: .now + 60, refresh: "key"), source: .own(gitHub) { _ in }).token() == "old")
        await #expect(throws: GitHubError.offline) { try await Logins(Login(token: "old", expires: .now - 60, refresh: "key"), source: .own(gitHub) { _ in }).token() }
    }

    @Test func theKeychainKeepsOneLogin() {
        let keychain = Keychain(service: "dev.local.Mergrove.tests"); defer { keychain.delete() }
        keychain.delete()
        #expect(keychain.load() == nil)
        #expect(keychain.save(Login(token: "one")) && keychain.save(Login(token: "two", refresh: "key")))
        #expect(keychain.load() == Login(token: "two", refresh: "key"))
        keychain.delete()
        #expect(keychain.load() == nil)
    }

    @Test func signingInAndOut() async throws {
        let name = "dev.local.Mergrove.tests", defaults = UserDefaults(suiteName: name)!, keychain = Keychain(service: name)
        defaults.removePersistentDomain(forName: name); keychain.delete()
        defer { defaults.removePersistentDomain(forName: name); keychain.delete() }
        // Left behind by somebody else on this Mac.
        defaults.set(["other/repo"], forKey: "pins"); defaults.set("other", forKey: "account")
        FakeGitHub.route = { line, _, login in
            if line.hasSuffix("device/code") { return (200, #"{"device_code":"device","user_code":"ABCD-1234","expires_in":60,"interval":1}"#) }
            if line.hasSuffix("access_token") { return (200, #"{"access_token":"mine","expires_in":28800,"refresh_token":"next"}"#) }
            return login == "Bearer mine" ? (200, line.hasSuffix("graphql") ? Self.list : "[]") : (401, "{}")
        }
        let store = Store(environment: ["MERGROVE_CLIENT": "app-id", "MERGROVE_GH": "/usr/bin/false"], defaults: defaults, network: network, keychain: keychain)
        func until(_ done: () -> Bool) async throws { for _ in 0..<60 where !done() { try await Task.sleep(for: .seconds(0.1)) }; #expect(done()) }

        var work = Task { await store.start() }
        try await until { store.account.needsSignIn }
        #expect(store.account.canSignIn && !store.ready)
        store.account.signIn()
        try await until { store.account.signingIn == .waiting(GitHubSignIn.Code(deviceCode: "device", userCode: "ABCD-1234", expiresIn: 60, interval: 1)) }
        try await until { store.account.access == .own }
        work.cancel(); work = Task { await store.start() }
        try await until { store.ready }
        #expect(store.account.name == "someone" && store.account.signingIn == nil && !store.account.needsSignIn)
        #expect(store.pinned.isEmpty && defaults.string(forKey: "account") == "someone")
        #expect(defaults.stringArray(forKey: "pins of other") == ["other/repo"])
        #expect(keychain.load()?.token == "mine")

        // Opening the app again takes the login from the Keychain.
        let again = Store(environment: ["MERGROVE_CLIENT": "app-id", "MERGROVE_GH": "/usr/bin/false"], defaults: defaults, network: network, keychain: keychain)
        let second = Task { await again.start() }
        try await until { again.ready }
        second.cancel()

        // Asking for more while signed in changes nothing until it's approved.
        defaults.set(Date.now, forKey: "hoursCounted")
        store.account.signIn()
        try await until { store.account.signingIn != nil && store.account.signingIn != .asking }
        #expect(store.ready && !store.account.needsSignIn)
        store.account.cancelSignIn()
        #expect(store.ready && store.account.signingIn == nil && defaults.object(forKey: "hoursCounted") != nil)
        store.account.signIn()
        try await until { !store.ready }
        #expect(store.account.signingIn == nil && !store.account.needsSignIn && defaults.object(forKey: "hoursCounted") == nil)
        store.drafts["a/b#1"] = "Unsent"
        store.signOut()
        work.cancel(); work = Task { await store.start() }
        try await until { store.account.needsSignIn && keychain.load() == nil }
        #expect(!store.ready && store.drafts.isEmpty && store.account.name == nil && store.account.access == Account.Access.none)
        work.cancel()
    }
} }
