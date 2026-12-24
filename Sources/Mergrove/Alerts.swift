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
    enum Permission { case unasked, allowed, refused }
    /// What turning them on came to. Declined is your own answer to macOS's question; blocked is macOS answering for you.
    enum Outcome { case on, off, declined, blocked }

    /// What you chose in the menu. It's kept while macOS doesn't allow alerts, so they start by themselves once it does.
    private(set) var wanted: Bool { didSet { defaults.set(wanted, forKey: "alerts") } }
    private(set) var on: Bool { didSet { stayAwake() } }
    private let defaults: UserDefaults
    @ObservationIgnored private var awake: (any NSObjectProtocol)?
    // What only macOS can do, and only for a real app. Tests put something else in its place.
    @ObservationIgnored var permission: () async -> Permission = { await AlertCenter.shared.permission() }
    @ObservationIgnored var ask: () async -> Bool = { await AlertCenter.shared.ask() }
    /// Answers whether macOS allows it.
    @ObservationIgnored var send: (Alert) async -> Bool = { await AlertCenter.shared.send($0) }
    @ObservationIgnored var takeBack: () -> Void = { AlertCenter.shared.takeBack() }
    @ObservationIgnored var inFront: () -> Bool = { NSApplication.shared.isActive }
    @ObservationIgnored var openSettings: () -> Void = {
        if let page = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")") { NSWorkspace.shared.open(page) }
    }

    init(defaults: UserDefaults, demo: Bool) {
        self.defaults = defaults
        wanted = !demo && defaults.bool(forKey: "alerts")
        // Until macOS has been asked, which is the first thing the app does.
        on = !demo && defaults.bool(forKey: "alerts")
        stayAwake()
    }

    /// macOS asks for permission once. If Mergrove quits before the answer, macOS takes that as a no and never asks again.
    func turn(_ wanted: Bool) async -> Outcome {
        guard wanted else { clear(); self.wanted = false; on = false; return .off }
        self.wanted = true
        let first = await permission() == .unasked
        if await ask() { on = true; return .on }
        on = false
        if first { self.wanted = false }
        return first ? .declined : .blocked
    }
    /// The answer can change in System Settings while you're away. Returns whether that has just turned them on.
    func check() async -> Bool {
        guard wanted else { return false }
        let allowed = await permission() == .allowed, news = allowed && !on
        // You may have turned them off in the meantime.
        guard wanted else { return false }
        if on != allowed { on = allowed }
        return news
    }
    /// Returns false when macOS no longer allows it.
    func tell(_ alert: Alert) async -> Bool {
        guard on, !inFront() else { return true }
        if await send(alert) { return true }
        on = false
        return false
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
    func permission() async -> Alerts.Permission {
        guard let center else { return .refused }
        return switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .unasked
        case .denied: .refused
        default: .allowed
        }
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
