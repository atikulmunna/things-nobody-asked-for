import AppKit
import Combine

/// Keeps the list of pinned windows and, 60 times a second while there are any, works out for each
/// one where it is and whether something else is in front of it.
@MainActor
final class PinManager: ObservableObject {
    @Published private(set) var pins: [PinnedWindow] = []

    private let prefs: Prefs
    private let ownPID = getpid()
    private var timer: Timer?
    private var mouseMonitor: Any?
    private var askedForScreenRecording = false
    private var subscriptions: Set<AnyCancellable> = []

    init(prefs: Prefs) {
        self.prefs = prefs
        // objectWillChange fires before the new value is stored.
        prefs.objectWillChange
            .sink { [weak self] _ in DispatchQueue.main.async { self?.restyle() } }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSColor.systemColorsDidChangeNotification)
            .sink { [weak self] _ in self?.restyle() }
            .store(in: &subscriptions)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                Trace.log("activated \(app?.localizedName ?? "?")")
                self?.tick()
            }
            .store(in: &subscriptions)
        workspace.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .sink { [weak self] _ in
                Trace.log("switched Space")
                self?.tick()
            }
            .store(in: &subscriptions)
        workspace.publisher(for: NSWorkspace.didTerminateApplicationNotification)
            .sink { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self?.pins.filter { $0.pid == app.processIdentifier }.forEach { self?.unpin($0, sound: false) }
            }
            .store(in: &subscriptions)
    }

    // MARK: Pinning

    enum ToggleResult {
        case pinned, unpinned, noWindow
    }

    /// Pins the window you're using, or unpins it if it's pinned already.
    @discardableResult
    func toggleFocusedWindow() -> ToggleResult {
        guard let (element, pid) = AXWindow.focused(), let id = AXWindow.windowID(of: element, pid: pid) else {
            Trace.log("no focused window to pin")
            NSSound.beep()
            return .noWindow
        }
        if let pin = pins.first(where: { $0.windowID == id }) {
            unpin(pin)
            return .unpinned
        }
        return pin(id, pid: pid, element: element) ? .pinned : .noWindow
    }

    /// Pins a window by number (for testing, and the menu).
    @discardableResult
    func pin(_ id: CGWindowID, pid knownPID: pid_t? = nil, element knownElement: AXUIElement? = nil) -> Bool {
        guard !pins.contains(where: { $0.windowID == id }) else { return true }
        // Only ordinary windows: floating panels, menus and the desktop are already where they go.
        guard let info = WindowList.info(id), info.layer == 0, info.pid != ownPID,
              info.bounds.width >= 40, info.bounds.height >= 40 else {
            Trace.log("window \(id) can't be pinned")
            NSSound.beep()
            return false
        }
        let pid = knownPID ?? info.pid
        let element = knownElement ?? AXWindow.element(for: id, pid: pid)
        let pin = PinnedWindow(windowID: id, pid: pid, element: element, bounds: info.bounds)
        pin.onInteraction = { [weak self] in self?.tick() }
        pin.onCaptureEnded = { [weak self, weak pin] in
            guard let self, let pin, WindowList.info(pin.windowID) == nil else { return }
            self.unpin(pin, sound: false)
        }
        style(pin)
        if !Permissions.screenRecording, !askedForScreenRecording {
            // Without it the pin gets its border but can't stay in front: ask now, once per launch.
            askedForScreenRecording = true
            Permissions.requestScreenRecording()
        }
        pin.startCapture()
        pins.append(pin)
        Trace.log("pinned \(pin.displayName) (window \(id), pid \(pid))")
        if prefs.playSounds { Self.play("Pop") }
        startFollowing()
        tick()
        return true
    }

    func unpin(_ pin: PinnedWindow, sound: Bool = true) {
        guard let index = pins.firstIndex(where: { $0 === pin }) else { return }
        pins.remove(at: index)
        pin.close()
        Trace.log("unpinned \(pin.displayName)")
        if sound, prefs.playSounds { Self.play("Tink") }
        if pins.isEmpty { stopFollowing() }
    }

    func unpinAll(sound: Bool = true) {
        let hadPins = !pins.isEmpty
        for pin in pins { unpin(pin, sound: false) }
        if sound, hadPins, prefs.playSounds { Self.play("Tink") }
    }

    /// Asks macOS to start the live views of windows pinned before Screen Recording was allowed.
    func startCaptures() {
        pins.forEach { $0.startCapture() }
    }

    func refreshTitles() {
        pins.forEach { $0.refreshTitle() }
    }

    private static func play(_ name: String) {
        guard let sound = NSSound(named: name)?.copy() as? NSSound else { return }
        sound.volume = 0.5
        sound.play()
    }

    private func restyle() {
        pins.forEach(style)
    }

    private func style(_ pin: PinnedWindow) {
        pin.applyStyle(width: prefs.borderWidth, color: prefs.borderColor, rounded: prefs.roundedCorners, visible: prefs.showBorder,
                       followSpaces: prefs.followSpaces)
    }

    // MARK: Following

    private func startFollowing() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // A click outside a pinned window you're using may bring another window over it: put the
        // live view up right away instead of a frame or two later.
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let location = NSEvent.mouseLocation
                // Clicks just outside the edge resize the window, so leave a margin.
                for pin in self.pins where !pin.isShowingMirror && !pin.frame.insetBy(dx: -8, dy: -8).contains(location) {
                    pin.holdMirror()
                }
            }
        }
    }

    private func stopFollowing() {
        timer?.invalidate()
        timer = nil
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
    }

    private func tick() {
        guard !pins.isEmpty else { return }
        let list = WindowList.onScreen()
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        for pin in pins {
            guard let index = list.firstIndex(where: { $0.id == pin.windowID }) else {
                if let away = WindowList.info(pin.windowID) {
                    pin.updateAway(away)  // minimized, hidden or on another Space
                } else {
                    unpin(pin, sound: false)  // closed
                }
                continue
            }
            let window = list[index]
            let above = list[..<index]
            let appIsFront = frontPID == pin.pid
            // While the window's app is in front, its sheets, popovers and Open panels sit inside
            // the window's frame: they belong to it and mustn't be covered.
            func belongsToWindow(_ other: WindowInfo) -> Bool {
                appIsFront && window.bounds.insetBy(dx: -2, dy: -2).contains(other.bounds)
            }
            func isOrdinary(_ other: WindowInfo) -> Bool {
                other.layer == 0 && other.pid != ownPID && other.alpha > 0.01 && !belongsToWindow(other)
            }
            // Focused: its app is in front and no other window of that app is in front of it.
            let focused = appIsFront && !above.contains { $0.pid == pin.pid && isOrdinary($0) }
            let covered = above.contains { isOrdinary($0) && $0.bounds.intersects(window.bounds) }
            pin.update(window, focused: focused, covered: covered)
            pin.excludeNewApps(onScreen: list)
        }
    }
}
