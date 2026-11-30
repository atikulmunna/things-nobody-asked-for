import AppKit

/// One pinned window: the border around it, and the live view that keeps it in front of other
/// apps' windows.
///
/// macOS doesn't let one app change another app's window level, so while you work elsewhere
/// GlassPin covers the real window with a floating panel showing a live capture of it. When you
/// click it, the real window comes forward and the live view steps aside, so you're typing into
/// the real thing.
@MainActor
final class PinnedWindow: Identifiable {
    static let borderLevel = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
    /// Used until the window's real corners are measured, or without Screen Recording.
    static let fallbackRadius: CGFloat = 16
    /// Dragging the live view this close to its top edge moves the window.
    static let titleBarHeight: CGFloat = 40

    let windowID: CGWindowID
    let pid: pid_t
    let element: AXUIElement?
    let appName: String
    private(set) var title: String?

    /// Called when you click the live view, so the manager can check focus at once.
    var onInteraction: (() -> Void)?
    /// Called when the capture ends because the window is gone.
    var onCaptureEnded: (() -> Void)?

    /// The window's frame in AppKit coordinates.
    private(set) var frame: CGRect = .zero
    private(set) var isShowingMirror = false

    private let borderPanel = OverlayPanel(level: PinnedWindow.borderLevel)
    private let borderView = BorderView()
    private let mirrorPanel = OverlayPanel(level: .floating)
    private let mirrorView = MirrorView()

    /// The window's frame in global coordinates (y down), as the window server reports it.
    private var bounds: CGRect
    private var stream: WindowStream?
    private var hasFrame = false
    /// The window's corner radius, measured from the capture, in points.
    private var cornerRadius: CGFloat?
    private var cornerAttempts = 0
    private var isOnScreen = false

    private var borderWidth: CGFloat = 4
    private var borderColor: NSColor = .controlAccentColor
    private var roundedCorners = true
    private var showsBorder = true

    private var isFocused = false
    private var isFullScreen = false
    /// After a click elsewhere: keep the live view up while the other window comes forward.
    private var holdMirrorUntil: CFTimeInterval = 0
    /// You clicked the live view while the window was already focused: something we took for a
    /// covering window isn't one, so don't cover the window again until it loses focus.
    private var ignoresCoveringWhileFocused = false
    private var drag: (mouse: CGPoint, origin: CGPoint)?
    private var offSpaceTicks = 0

    init(windowID: CGWindowID, pid: pid_t, element: AXUIElement?, bounds: CGRect) {
        self.windowID = windowID
        self.pid = pid
        self.element = element
        appName = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "Window"
        title = element.flatMap(AXWindow.title)
        self.bounds = bounds
        frame = Screens.appKitRect(bounds)

        borderView.autoresizingMask = [.width, .height]
        borderPanel.contentView = borderView
        borderPanel.ignoresMouseEvents = true

        mirrorView.autoresizingMask = [.width, .height]
        mirrorPanel.contentView = mirrorView
        mirrorPanel.alphaValue = 0
        mirrorPanel.ignoresMouseEvents = true
        // A window shadow, traced from the captured window's shape, so it looks like a window on top.
        mirrorPanel.hasShadow = true
        mirrorView.onMouseDown = { [weak self] event in self?.mirrorMouseDown(event) }
        mirrorView.onMouseDragged = { [weak self] _ in self?.mirrorMouseDragged() }
        mirrorView.onMouseUp = { [weak self] _ in self?.drag = nil }
        mirrorView.onScroll = { [weak self] event in self?.forwardScroll(event) }
        layoutPanels()
    }

    var displayName: String {
        guard let title, title != appName else { return appName }
        return "\(appName) — \(title)"
    }

    func refreshTitle() {
        if let element, let title = AXWindow.title(of: element) { self.title = title }
    }

    // MARK: Style

    func applyStyle(width: CGFloat, color: NSColor, rounded: Bool, visible: Bool) {
        borderWidth = width
        borderColor = color
        roundedCorners = rounded
        showsBorder = visible
        restyle()
    }

    private func restyle() {
        let radius = cornerRadius ?? Self.fallbackRadius
        // The live view always takes the window's own shape; the border follows the setting.
        mirrorView.cornerRadius = radius
        let borderRadius = roundedCorners ? radius : 0
        borderView.style = BorderStyle(width: borderWidth, color: borderColor, topRadius: borderRadius, bottomRadius: borderRadius)
        layoutPanels()
        if !showsBorder { borderPanel.orderOut(nil) }
    }

    // MARK: Following the window

    /// Called every frame with where the window is now (nil while it's minimized, hidden or on
    /// another Space), whether it's the window you're using, and whether another app's window is
    /// on top of it.
    func update(_ info: WindowInfo?, focused: Bool, covered: Bool) {
        isOnScreen = info != nil
        guard let info else {
            hidePanels()
            return
        }
        if info.bounds != bounds {
            bounds = info.bounds
            if drag == nil {
                frame = Screens.appKitRect(bounds)
                layoutPanels()
            }
            followWithCapture()
        }
        let screen = Screens.screen(for: frame)
        isFullScreen = screen.map { $0.frame == frame } ?? false
        if !focused { ignoresCoveringWhileFocused = false }
        isFocused = focused

        let now = CACurrentMediaTime()

        let wantsMirror = !isFullScreen
            && (!focused || (covered && !ignoresCoveringWhileFocused) || drag != nil || now < holdMirrorUntil)
        setMirror(wantsMirror && hasFrame)
        showPanels()
    }

    /// Puts the live view up straight away: you clicked outside the window, and whatever you
    /// clicked is about to come forward.
    func holdMirror() {
        guard hasFrame, !isFullScreen, frame.width > 0 else { return }
        holdMirrorUntil = CACurrentMediaTime() + 0.3
        setMirror(true)
    }

    private func setMirror(_ visible: Bool) {
        guard visible != isShowingMirror else { return }
        isShowingMirror = visible
        // The panel stays ordered in (at alpha 0) so it can appear within a frame.
        mirrorPanel.alphaValue = visible ? 1 : 0
        mirrorPanel.ignoresMouseEvents = !visible
        Trace.log("\(displayName): \(visible ? "live view" : "real window")")
    }

    private func layoutPanels() {
        guard frame.width > 0, frame.height > 0 else { return }
        if mirrorPanel.frame != frame {
            mirrorPanel.setFrame(frame, display: false)
            mirrorView.placeImage()
        }
        let borderFrame = frame.insetBy(dx: -borderWidth, dy: -borderWidth)
        if borderPanel.frame != borderFrame { borderPanel.setFrame(borderFrame, display: true) }
    }

    private func showPanels() {
        let panels = showsBorder && !isFullScreen ? [mirrorPanel, borderPanel] : [mirrorPanel]
        if !(showsBorder && !isFullScreen), borderPanel.isVisible { borderPanel.orderOut(nil) }
        // The window is on this Space, so the panels belong here too. A panel left on another Space
        // is moved by ordering it out and in again (after a few frames, to let Space switches settle).
        if panels.contains(where: { $0.isVisible && !$0.isOnActiveSpace }) {
            offSpaceTicks += 1
            guard offSpaceTicks >= 4 else { return }
            panels.forEach { $0.orderOut(nil) }
        }
        offSpaceTicks = 0
        for panel in panels where !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func hidePanels() {
        offSpaceTicks = 0
        for panel in [mirrorPanel, borderPanel] where panel.isVisible && panel.isOnActiveSpace {
            panel.orderOut(nil)
        }
    }

    // MARK: Capture

    func startCapture() {
        guard stream == nil else { return }
        guard Permissions.screenRecording else {
            Trace.log("no Screen Recording access: border only")
            return
        }
        // GlassPin's panels must exist before the capture starts, so it can leave them out.
        showPanels()
        let stream = WindowStream(windowID: windowID, onFrame: { [weak self] frame in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.received(frame) } }
        }, onStop: { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.captureStopped() } }
        })
        self.stream = stream
        let screen = Screens.screen(for: frame)
        let (bounds, scale, framesPerSecond) = (bounds, screen?.backingScaleFactor ?? 2, screen?.maximumFramesPerSecond ?? 60)
        Task { @MainActor [weak self] in
            do {
                try await stream.start(windowBounds: bounds, scale: scale, framesPerSecond: framesPerSecond)
                self?.followWithCapture()
            } catch {
                Trace.log("can't capture \(self?.displayName ?? "window"): \(error.localizedDescription)")
                if self?.stream === stream { self?.stream = nil }
            }
        }
    }

    /// Leaves apps that opened after the capture started out of it.
    func excludeNewApps(onScreen windows: [WindowInfo]) {
        stream?.excludeNewApps(onScreen: windows)
    }

    private func followWithCapture() {
        guard let stream else { return }
        let screen = Screens.screen(for: frame)
        let onSameDisplay = stream.follow(windowBounds: bounds, scale: screen?.backingScaleFactor ?? 2,
                                          framesPerSecond: screen?.maximumFramesPerSecond ?? 60)
        if !onSameDisplay {
            // Moved to another display: capture that one instead.
            Trace.log("\(displayName) moved to another display")
            stream.stop()
            self.stream = nil
            hasFrame = false
            setMirror(false)
            startCapture()
        }
    }

    private func received(_ frame: WindowStream.Frame) {
        guard stream != nil else { return }
        mirrorView.show(frame)
        if !hasFrame {
            hasFrame = true
            mirrorPanel.invalidateShadow()
        }
        if cornerRadius == nil, cornerAttempts < 10, isOnScreen, frame.area.contains(bounds) {
            cornerAttempts += 1
            measureCorners(in: frame)
        }
    }

    /// Finds the window's corner radius in its first frame, from where its pixels stand out from the
    /// capture's background in the margin around it.
    private func measureCorners(in frame: WindowStream.Frame) {
        let surface = frame.surface
        let scale = CGFloat(surface.width) / frame.area.width
        let window = CGRect(x: (bounds.minX - frame.area.minX) * scale, y: (bounds.minY - frame.area.minY) * scale,
                            width: bounds.width * scale, height: bounds.height * scale)
        // The margin's top-left pixel is background, unless the window touches the display's edge.
        let background = window.minX >= 2 && window.minY >= 2 ? surface.color(at: 0, 0) ?? (0, 0, 0) : (0, 0, 0)
        guard let radius = surface.cornerRadius(in: window, background: background) else {
            Trace.log("\(displayName): couldn't measure corners")
            return
        }
        // Anything rounder than this is a misreading (dark content right up to the edge).
        cornerRadius = radius / scale > 40 ? Self.fallbackRadius : radius / scale
        Trace.log("\(displayName): corners \(cornerRadius!) pt (background \(background))")
        restyle()
    }

    private func captureStopped() {
        stream = nil
        hasFrame = false
        setMirror(false)
        onCaptureEnded?()
    }

    // MARK: Clicking the live view

    private func mirrorMouseDown(_ event: NSEvent) {
        holdMirrorUntil = 0
        if isFocused { ignoresCoveringWhileFocused = true }
        AXWindow.bringToFront(element, pid: pid)
        // Dragging from the title bar moves the window, as it would the real one.
        let fromTop = mirrorPanel.frame.height - event.locationInWindow.y
        if event.type == .leftMouseDown, fromTop <= Self.titleBarHeight, let element, let origin = AXWindow.position(of: element) {
            drag = (NSEvent.mouseLocation, origin)
        }
        onInteraction?()
    }

    private func mirrorMouseDragged() {
        guard let drag, let element else { return }
        let mouse = NSEvent.mouseLocation
        let origin = CGPoint(x: drag.origin.x + mouse.x - drag.mouse.x, y: drag.origin.y - (mouse.y - drag.mouse.y))
        AXWindow.setPosition(origin, of: element)
        // Move the overlays now rather than on the next tick, so they don't trail behind.
        let height = NSScreen.screens.first?.frame.height ?? 0
        frame.origin = CGPoint(x: origin.x, y: height - origin.y - frame.height)
        layoutPanels()
    }

    /// Scrolling over the live view scrolls the real window, as scrolling a background window does.
    private func forwardScroll(_ event: NSEvent) {
        guard let copy = event.cgEvent?.copy() else { return }
        copy.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(windowID))
        copy.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(windowID))
        copy.postToPid(pid)
    }

    // MARK: Unpinning

    func close() {
        stream?.stop()
        stream = nil
        for panel in [mirrorPanel, borderPanel] {
            panel.orderOut(nil)
            panel.close()
        }
    }
}
