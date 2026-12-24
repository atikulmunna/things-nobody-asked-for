import AppKit
import UserNotifications

/// News of finished runs in one pinned repository, and the run that a click on it opens.
struct Alert: Equatable, Sendable {
    let title: String, text: String
    let repo: String, run: Int
}

/// Tells you about finished runs while Mergrove isn't in front. Off until you turn it on.
@MainActor @Observable
final class Alerts {
    static let refused = "macOS doesn't allow alerts from Mergrove. You can change that in System Settings › Notifications"

    private(set) var on: Bool { didSet { defaults.set(on, forKey: "alerts"); stayAwake() } }
    private let defaults: UserDefaults
    @ObservationIgnored private var awake: (any NSObjectProtocol)?
    // What only macOS can do, and only for a real app. Tests put something else in its place.
    @ObservationIgnored var ask: () async -> Bool = { await AlertCenter.shared.ask() }
    /// Answers whether macOS allows it.
    @ObservationIgnored var send: (Alert) async -> Bool = { await AlertCenter.shared.send($0) }
    @ObservationIgnored var takeBack: () -> Void = { AlertCenter.shared.takeBack() }
    @ObservationIgnored var inFront: () -> Bool = { NSApplication.shared.isActive }

    init(defaults: UserDefaults, demo: Bool) {
        self.defaults = defaults
        on = !demo && defaults.bool(forKey: "alerts")
        stayAwake()
    }

    /// macOS asks for permission the first time. Returns what went wrong, if anything did.
    func turn(_ wanted: Bool) async -> String? {
        if wanted, await !ask() { return Self.refused }
        if !wanted { clear() }
        on = wanted
        return nil
    }
    func tell(_ alert: Alert) async -> String? {
        guard on, !inFront() else { return nil }
        if await send(alert) { return nil }
        on = false
        return Self.refused
    }
    /// Takes the ones already shown out of Notification Center.
    func clear() { if on { takeBack() } }

    /// macOS may slow down an app you can't see, and the news would come late. The Mac itself can still go to sleep.
    private func stayAwake() {
        if on, awake == nil { awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching workflow runs") }
        if !on, let activity = awake { ProcessInfo.processInfo.endActivity(activity); awake = nil }
    }
}

/// macOS's side of the alerts.
@MainActor final class AlertCenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AlertCenter()
    /// Notification Center knows only apps. Asked by a bare program, it ends the program.
    private let center = Bundle.main.bundleURL.pathExtension == "app" ? UNUserNotificationCenter.current() : nil
    private var open: ((_ repo: String, _ run: Int) -> Void)?

    /// Has to happen while the app starts, or a click that starts the app is lost.
    func listen(_ open: @escaping (_ repo: String, _ run: Int) -> Void) {
        self.open = open
        center?.delegate = self
    }
    func ask() async -> Bool { (try? await center?.requestAuthorization(options: .alert)) ?? false }
    func send(_ alert: Alert) async -> Bool {
        guard let center else { return false }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.text
        content.threadIdentifier = alert.repo
        content.userInfo = ["repo": alert.repo, "run": alert.run]
        do { try await center.add(UNNotificationRequest(identifier: "\(alert.repo)/\(alert.run)", content: content, trigger: nil)) }
        catch let error as UNError where error.code == .notificationsNotAllowed { return false }
        catch {}
        return true
    }
    func takeBack() { center?.removeAllDeliveredNotifications() }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let about = response.notification.request.content.userInfo
        if let repo = about["repo"] as? String, let run = about["run"] as? Int { Task { @MainActor in self.open?(repo, run) } }
        done()
    }
}
