import Foundation
import Testing
@testable import Mergrove

/// Alerts about finished runs. macOS's part is replaced, because it works only for a real app.
extension OneAtATime { @MainActor @Suite(.serialized) struct AlertTests {
    let store: Store, kept: UserDefaults
    final class Seen { var alerts: [Alert] = [], asked = 0, takenBack = 0, allowed = true, inFront = false, permission = Alerts.Permission.unasked, settings = 0 }
    let seen = Seen()

    init() throws {
        FakeGitHub.sent = []; FakeGitHub.answer = (200, "{}"); FakeGitHub.route = nil
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeGitHub.self]
        kept = try #require(UserDefaults(suiteName: "mergrove-tests-alerts"))
        kept.removePersistentDomain(forName: "mergrove-tests-alerts")
        store = Store(environment: ["MERGROVE_PINS": "a/b"], client: GitHubClient(token: "test", config: config), defaults: kept)
        store.alerts.permission = { [seen] in seen.permission }
        store.alerts.ask = { [seen] in seen.asked += 1; seen.permission = seen.allowed ? .allowed : .refused; return seen.allowed }
        store.alerts.openSettings = { [seen] in seen.settings += 1 }
        store.alerts.send = { [seen] in if seen.allowed { seen.alerts.append($0) }; return seen.allowed }
        store.alerts.takeBack = { [seen] in seen.takenBack += 1 }
        store.alerts.inFront = { [seen] in seen.inFront }
    }
    nonisolated static func run(_ id: Int, _ result: String?, _ name: String = "Tests", status: String? = nil) -> String {
        #"{"id":\#(id),"workflow_id":\#(name.count),"run_number":\#(id),"name":"\#(name)","status":"\#(status ?? (result == nil ? "in_progress" : "completed"))","#
        + #""conclusion":\#(result.map { "\"\($0)\"" } ?? "null"),"run_started_at":"2026-12-24T10:00:00Z","created_at":"2026-12-24T10:00:00Z","updated_at":"2026-12-24T10:02:10Z"}"#
    }
    /// GitHub's answer the next time the app looks, newest first.
    func look(_ runs: String...) async throws {
        let list = runs.joined(separator: ",")
        FakeGitHub.route = { line, _, _ in line.contains("/jobs") ? (200, #"{"jobs":[]}"#) : (200, #"{"workflow_runs":[\#(list)]}"#) }
        try await store.watcher.checkRuns("a/b")
        // The alert goes out on its own, so that a slow answer from macOS holds nothing up.
        try await Task.sleep(for: .milliseconds(30))
    }

    @Test func offUntilTurnedOn() async throws {
        try await look(Self.run(1, nil)); try await look(Self.run(1, "failure"))
        #expect(seen.alerts.isEmpty && seen.asked == 0 && store.notice?.text == "b: Tests failed after 2m 10s")
        await store.tellMe(true)
        #expect(seen.asked == 1 && store.alerts.on && Alerts(defaults: kept, demo: false).on)
        try await look(Self.run(2, nil), Self.run(1, "failure")); try await look(Self.run(2, "success"), Self.run(1, "failure"))
        #expect(seen.alerts == [Alert(title: "b", text: "Tests passed in 2m 10s", repo: "a/b", run: 2)])
        await store.tellMe(false)
        try await look(Self.run(3, nil)); try await look(Self.run(3, "success"))
        #expect(seen.alerts.count == 1 && seen.takenBack == 1 && !Alerts(defaults: kept, demo: false).on)
    }

    @Test func quietWhileInFront() async throws {
        await store.tellMe(true); seen.inFront = true
        try await look(Self.run(1, nil)); try await look(Self.run(1, "cancelled"))
        #expect(seen.alerts.isEmpty && store.notice?.text == "b: Tests was cancelled")
    }

    @Test func aShortRunIsNotMissed() async throws {
        await store.tellMe(true)
        // What was there before Mergrove looked for the first time isn't news.
        try await look(Self.run(1, "failure")); #expect(seen.alerts.isEmpty && store.notice?.route == nil)
        try await look(Self.run(2, "success", "Lint"), Self.run(1, "failure"))
        #expect(seen.alerts.map(\.text) == ["Lint passed in 2m 10s"])
        try await look(Self.run(2, "success", "Lint"), Self.run(1, "failure")); #expect(seen.alerts.count == 1)
    }

    @Test func manyAtOnceAreOneAlert() async throws {
        await store.tellMe(true)
        try await look(Self.run(1, nil))
        try await look(Self.run(5, "skipped", "Docs"), Self.run(4, "success", "Lint"), Self.run(3, "failure", "Build"), Self.run(2, "cancelled", "Deploy"), Self.run(1, "success"))
        // A click leads to the one that needs you.
        #expect(seen.alerts == [Alert(title: "b", text: "4 runs finished, 1 failed, 1 cancelled", repo: "a/b", run: 3)])
    }

    @Test func waitingForApprovalIsNotFinished() async throws {
        await store.tellMe(true)
        try await look(Self.run(1, nil)); try await look(Self.run(1, nil, status: "waiting"))
        #expect(seen.alerts.isEmpty && store.notice?.route == nil)
        try await look(Self.run(1, "success")); #expect(seen.alerts.count == 1)
    }

    @Test func withoutPermissionItStaysOff() async throws {
        seen.allowed = false
        await store.tellMe(true)
        #expect(!store.alerts.on && !store.alerts.wanted && store.notice == nil)
        // Allowed at first, and forbidden later in System Settings: the menu must not go on saying it's on.
        seen.allowed = true; await store.tellMe(true); seen.allowed = false
        try await look(Self.run(1, nil)); try await look(Self.run(1, "success"))
        #expect(seen.alerts.isEmpty && !store.alerts.on && store.notice?.opensSettings == true && store.notice?.passed == false)
    }

    @Test func itSaysThatMacOSIsAsking() async throws {
        store.alerts.ask = { [seen] in while seen.asked == 0 { try? await Task.sleep(for: .milliseconds(5)) }; return true }
        let turning = Task { await store.tellMe(true) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(store.notice?.waits == true && !store.alerts.on)
        store.clearNotice(); #expect(store.notice != nil)
        seen.asked = 1; await turning.value
        #expect(store.alerts.on && store.notice?.waits == false && store.notice?.passed == true)
    }

    /// Mergrove quit while macOS was asking, so macOS said no by itself.
    @Test func allowedLaterInSystemSettings() async throws {
        seen.allowed = false; seen.permission = .refused
        await store.tellMe(true)
        #expect(!store.alerts.on && store.alerts.wanted && store.notice?.opensSettings == true && store.notice?.passed == false)
        store.notice = nil; await store.checkAlerts()
        #expect(!store.alerts.on && store.notice == nil)
        seen.permission = .allowed; await store.checkAlerts()
        #expect(store.alerts.on && store.notice?.passed == true)
        // Coming back again isn't news.
        store.notice = nil; await store.checkAlerts(); #expect(store.alerts.on && store.notice == nil)
        // Forbidden there again: the menu no longer says they're on, but the wish stays for next time.
        seen.permission = .refused; await store.checkAlerts()
        #expect(!store.alerts.on && Alerts(defaults: kept, demo: false).wanted)
    }

    @Test func notWantedStaysOffWhateverMacOSAllows() async throws {
        seen.permission = .allowed; await store.checkAlerts()
        #expect(!store.alerts.on && store.notice == nil && seen.asked == 0)
        await store.tellMe(true); await store.tellMe(false); await store.checkAlerts()
        #expect(!store.alerts.on && !store.alerts.wanted)
    }

    @Test func aClickOpensTheRun() async throws {
        try await look(Self.run(1, nil)); try await look(Self.run(1, "failure"))
        store.openRun(1, of: "a/b")
        #expect(store.path == [.run("a/b", 1)] && store.notice == nil)
    }
} }
