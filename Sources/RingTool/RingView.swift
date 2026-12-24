import AppKit

private struct Spring {
    var x = 0.0, v = 0.0
    mutating func step(to target: Double, _ k: Double, _ c: Double, _ dt: Double, still: Bool) {
        if still { x = target; v = 0; return }
        for _ in 0..<2 { v += ((target - x) * k - v * c) * dt / 2; x += v * dt / 2 }
    }
}

@MainActor
private final class PinState {
    let pin: Pin
    let layer = CALayer()
    var angle: Double?, gap = 0.0, kick = Spring(), offset = CGVector.zero, position = CGPoint.zero
    private var signature = ""
    init(_ pin: Pin, scale: CGFloat) {
        self.pin = pin
        layer.bounds = CGRect(x: 0, y: 0, width: 72, height: 72); layer.contentsScale = scale; layer.opacity = 0
        layer.shadowRadius = 7; layer.shadowOffset = CGSize(width: 0, height: -4); layer.shadowOpacity = Store.shared.floating ? 0.38 : 0
        refreshIcon()
    }
    /// Redraws the icon if the folder's colour, symbol or tags, or the app, changed since it was drawn.
    @discardableResult func refreshIcon() -> Bool {
        let now = pin.iconSignature
        guard now != signature else { return false }
        signature = now; layer.contents = pin.image().layerContents(forContentsScale: layer.contentsScale * 1.4); return true
    }
}

private final class ToolState {
    let tool: WheelTool, layer = CALayer(), scale: CGFloat
    var kick = Spring(), grow = Spring(), position = CGPoint.zero, lit = false, dark = true
    init(_ tool: WheelTool, scale: CGFloat) {
        self.tool = tool; self.scale = scale
        layer.bounds = CGRect(x: 0, y: 0, width: 72, height: 72); layer.contentsScale = scale; layer.opacity = 0
        layer.contents = tool.image().layerContents(forContentsScale: scale)
    }
    func setLit(_ on: Bool) { if on != lit { lit = on; redraw() } }
    func setDark(_ on: Bool) { if on != dark { dark = on; redraw() } }
    private func redraw() { layer.contents = tool.image(lit: lit, dark: dark).layerContents(forContentsScale: scale) }
}

/// The ring itself. Coordinates in here have y pointing down, with the hub at the right edge.
@MainActor
final class RingView: NSView, NSDraggingSource {
    /// The ring is laid out in design units; `zoom` sets its real size on screen.
    static let design = CGSize(width: 600, height: 720), zoom = 0.85
    static let size = CGSize(width: 510, height: 612)
    private static let pinType = NSPasteboard.PasteboardType("io.github.atikulmunna.mactoys.ring.pin")
    private let W = Double(design.width), CY = Double(design.height) / 2, H = Double(design.height), Z = zoom, R = 235.0, pinR = 176.0, step = 26.0
    private let toolR = 71.0, shownPins = 7

    private let renderer: GlassRenderer, glass: GlassLayers
    private let pinHost = CALayer(), pill: LabelLayer
    private var link: CADisplayLink?, last = 0.0, awakeUntil = 0.0
    private var states: [PinState] = []
    private var tools: [ToolState]
    private var hoveredTool: ToolState?, landing: Int?

    private var open = Spring(), rot = Spring(), hover = Spring(), focusX = Spring(), focusY = Spring(), focusR = Spring(x: -30), near = Spring()
    private var rotTarget = 0.0, previousRot = 0.0, pointerAngle = 0.0, detent = 0, nearY = 0.0
    private var ripple: (x: Double, y: Double, t: Double)?
    private var pointer = CGPoint(x: -999, y: 0), distance = 9999.0, angle = 0.0
    private var focused: PinState?
    private var press: (id: String?, start: CGPoint, angle: Double, rot: Double, spinning: Bool)?
    private var dragPoint: CGPoint?, draggingOwnPin = false
    /// A pin or tool picked up by holding it: it follows the pointer, and the others keep its slot open.
    private var moving: PinState?, movingTool: ToolState?, moveSlot = 0, toolSlot = 0
    private var toolPress: (tool: ToolState, start: CGPoint)?
    private var message: (text: String, action: String, undo: (() -> Void)?)?
    /// `leaveWork` closes the ring after a click; unlike `closeWork`, moving the pointer doesn't call it off.
    private var closeWork, leaveWork, dwellWork, messageWork, snapWork, holdWork: DispatchWorkItem?
    /// How long to hold a pin or tool before it lifts and can be moved.
    private static let holdDelay = 0.33

    private(set) var wantsOpen = false
    /// Where the pointer is and how items open; the self-test swaps these.
    var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }
    var openItem: (URL) -> Void = { Pin.openInFront($0) }
    var runTool: ((WheelTool) -> Void)?
    var pressedButtons: () -> Int = { NSEvent.pressedMouseButtons }
    /// A file drag is under way somewhere on screen, so the ring may catch it.
    var fileDragActive = false
    var hidesHandle = false { didSet { wake() } }

    init?(scale: CGFloat) {
        guard let renderer = GlassRenderer(size: Self.size, scale: scale) else { return nil }
        self.renderer = renderer; glass = GlassLayers(size: Self.size, scale: scale, zoom: Self.zoom)
        tools = Store.shared.tools.map { ToolState($0, scale: scale) }
        pill = LabelLayer(scale: scale)
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        layer = CALayer(); wantsLayer = true
        layer?.addSublayer(glass.root); layer?.addSublayer(pinHost); layer?.addSublayer(pill)
        pinHost.frame = bounds
        states = Store.shared.pins.map { PinState($0, scale: scale) }; states.forEach { pinHost.addSublayer($0.layer) }; tools.forEach { pinHost.addSublayer($0.layer) }
        focusX.x = W - 203; focusY.x = CY; nearY = CY
        registerForDraggedTypes([.fileURL, Self.pinType])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self))
        applyLook()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    /// Glass Ring switched off: stop the animation clock for good.
    func shutDown() { link?.invalidate(); link = nil; cancel(\.closeWork); cancel(\.leaveWork); cancel(\.dwellWork); cancel(\.messageWork); cancel(\.snapWork) }

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyLook() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow(); guard window != nil, link == nil else { return }
        let link = displayLink(target: self, selector: #selector(tick(_:))); link.add(to: .main, forMode: .common); self.link = link; wake()
    }
    private var isDark: Bool { Store.shared.theme == .system ? systemIsDark : Store.shared.theme == .dark }
    private var systemIsDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
    func applyLook() { states.forEach { $0.layer.shadowOpacity = Store.shared.floating ? 0.38 : 0 }; tools.forEach { $0.setDark(isDark) }; pill.setDark(isDark); glass.setLook(Store.shared.style, frost: Store.shared.frost, dark: isDark); wake() }
    /// Called when the choice of tools changes.
    func toolsChanged() {
        if let t = movingTool { tools.insert(t, at: min(toolSlot, tools.count)); movingTool = nil; toolPress = nil }
        let old = tools; hoveredTool = nil
        tools = Store.shared.tools.map { t in old.first { $0.tool == t } ?? ToolState(t, scale: layer?.contentsScale ?? 2) }
        old.filter { o in !tools.contains { $0 === o } }.forEach { $0.layer.removeFromSuperlayer() }
        tools.filter { $0.layer.superlayer == nil }.forEach { pinHost.addSublayer($0.layer) }
        refreshTools(); applyLook()
    }
    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // MARK: - Left or right

    private var onLeft: Bool { Store.shared.onLeft }
    /// Design units to this view's points (y up), mirrored when the ring is on the left edge.
    func viewPoint(_ p: CGPoint) -> CGPoint { CGPoint(x: onLeft ? Self.size.width - p.x * Z : p.x * Z, y: (H - p.y) * Z) }
    func designPoint(_ p: CGPoint) -> CGPoint { CGPoint(x: (onLeft ? Self.size.width - p.x : p.x) / Z, y: H - p.y / Z) }
    /// Called when the ring moves to the other edge.
    func sideChanged() { cancel(\.dwellWork); setOpen(false); open = Spring(); near = Spring(); wake() }
    private var edgeHalf: Double { Store.shared.edgeLength.half }

    // MARK: - Opening and closing

    private var spareWork: DispatchWorkItem?
    func wake() { awakeUntil = CACurrentMediaTime() + 1.4; spareWork?.cancel(); spareWork = nil; if link?.isPaused == true { last = 0; link?.isPaused = false } }
    private func after(_ slot: ReferenceWritableKeyPath<RingView, DispatchWorkItem?>, _ delay: Double, _ body: @escaping @MainActor () -> Void) {
        self[keyPath: slot]?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?[keyPath: slot] = nil; body(); self?.wake() } }
        self[keyPath: slot] = work; DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    private func cancel(_ slot: ReferenceWritableKeyPath<RingView, DispatchWorkItem?>) { self[keyPath: slot]?.cancel(); self[keyPath: slot] = nil }

    func setOpen(_ value: Bool) {
        cancel(\.dwellWork); cancel(\.closeWork); cancel(\.leaveWork); guard value != wantsOpen else { return }
        wantsOpen = value; if value { rotTarget = 0; rot = Spring(); previousRot = 0; detent = 0; states.forEach { $0.angle = nil; $0.refreshIcon() }; refreshTools(); tap() }; wake()
    }
    private var isMoving: Bool { moving != nil || movingTool != nil }
    private func closeSoon(_ delay: Double) { if wantsOpen, closeWork == nil, press == nil, toolPress == nil, !isMoving, message?.undo == nil { after(\.closeWork, delay) { [weak self] in self?.setOpen(false) } } }
    private func tap() { if Store.shared.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) } }

    /// Called for every pointer move near the ring, wherever the pointer is.
    func pointerMoved(to screenPoint: NSPoint) {
        guard let window else { return }
        pointer = designPoint(CGPoint(x: screenPoint.x - window.frame.minX, y: screenPoint.y - window.frame.minY))
        (distance, angle) = polar(pointer)
        // The ring opens only along the edge you can see (its rounded ends included); a file being
        // dragged in gets a little more room, so a drop doesn't miss.
        let atEdge = pointer.x > W - 4 && pointer.x < W + 2 && abs(pointer.y - CY) < min(355, edgeHalf + 16)
        let reachable = fileDragActive ? pointer.x > W - 40 && abs(pointer.y - CY) < min(355, edgeHalf + 48) : atEdge && pressedButtons() == 0
        if !wantsOpen {
            if reachable { if dwellWork == nil { after(\.dwellWork, fileDragActive ? 0.05 : Store.shared.delay) { [weak self] in self?.setOpen(true) } } } else { cancel(\.dwellWork) }
        } else if distance < R + 64 || dragPoint != nil { cancel(\.closeWork) } else { closeSoon(0.35) }
        let onRing = wantsOpen && (distance > 112 && distance < R + 30 || distance > 40 && distance < 102)
        let takes = press != nil || toolPress != nil || isMoving || onRing || pillContainsPointer || (fileDragActive && wantsOpen && distance < R + 110)
        if window.ignoresMouseEvents == takes { window.ignoresMouseEvents = !takes }
        if wantsOpen || pointer.x > W - 260 || near.x > 0.01 { wake() }
    }
    private var pillContainsPointer: Bool { message?.undo != nil && wantsOpen && pill.opacity > 0.5 && pill.frame.contains(viewPoint(pointer)) }
    private func polar(_ p: CGPoint) -> (Double, Double) { (hypot(p.x - W, p.y - CY), atan2(p.y - CY, max(1, W - p.x)) * 180 / .pi) }
    private func place(_ a: Double, _ r: Double) -> CGPoint { CGPoint(x: W - cos(a * .pi / 180) * r, y: CY + sin(a * .pi / 180) * r) }

    override func mouseMoved(with event: NSEvent) { pointerMoved(to: pointerLocation()) }
    override func mouseEntered(with event: NSEvent) { pointerMoved(to: pointerLocation()) }
    override func mouseExited(with event: NSEvent) { pointerMoved(to: pointerLocation()) }

    // MARK: - Spinning, clicking, dragging off

    /// Pins run down the ring in order and scroll once there are more than fit. While one is held,
    /// its slot (`moveSlot`) stays open among the others.
    private var slots: Int { states.count + (moving == nil ? 0 : 1) }
    private var first: Double { slots > shownPins ? -78 : -Double(slots - 1) / 2 * step }
    private func bound() { rotTarget = min(0, max(-Double(max(0, slots - shownPins)) * step, rotTarget)) }
    private func snap() { rotTarget = (rotTarget / step).rounded() * step; bound(); wake() }
    private func target(_ i: Int) -> Double { first + Double(moving != nil && i >= moveSlot ? i + 1 : i) * step + rot.x }
    /// Scrolls just far enough to show slot `i`.
    private func reveal(_ i: Int) {
        bound(); let a = first + Double(i) * step + rotTarget
        if a > 78 { rotTarget -= a - 78 } else if a < -78 { rotTarget += -78 - a }; bound()
    }

    override func scrollWheel(with event: NSEvent) {
        guard wantsOpen else { return }
        let d = abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) ? event.scrollingDeltaY : event.scrollingDeltaX
        if toolUnderPointer?.tool == .keyboardLight {
            guard KeyboardLight.shared.isAvailable else { return }
            setLight(KeyboardLight.shared.level + d * (event.hasPreciseScrollingDeltas ? 0.004 : 0.05)); return
        }
        rotTarget += min(90, max(-90, d * (event.hasPreciseScrollingDeltas ? 1 : 12))) * 0.24; bound()
        after(\.snapWork, 0.12) { [weak self] in self?.snap() }; wake()
    }
    override func mouseDown(with event: NSEvent) {
        pointerMoved(to: pointerLocation())
        if pillContainsPointer { let undo = message?.undo; message = nil; undo?(); wake(); return }
        // Tools run when the button comes up, so holding one can pick it up instead.
        if let t = toolUnderPointer {
            hoveredTool = t; toolPress = (t, pointer)
            after(\.holdWork, Self.holdDelay) { [weak self] in self?.pickUp(t) }; return
        }
        let hit = states.min { hypot($0.position.x - pointer.x, $0.position.y - pointer.y) < hypot($1.position.x - pointer.x, $1.position.y - pointer.y) }
        let id = hit.flatMap { hypot($0.position.x - pointer.x, $0.position.y - pointer.y) < 38 ? $0.pin.id : nil }
        press = (id, pointer, angle, rotTarget, false)
        if let id { after(\.holdWork, Self.holdDelay) { [weak self] in self?.pickUp(id) } }
    }
    override func mouseDragged(with event: NSEvent) {
        pointerMoved(to: pointerLocation())
        if let m = moving {
            // Out past the ring, a held pin becomes a drag that removes it, as before.
            if distance > R + 38 {
                let id = m.pin.id; states.insert(m, at: min(moveSlot, states.count)); moving = nil; press = nil; dragOff(id, event); return
            }
            follow(); wake(); return
        }
        if movingTool != nil { follow(); wake(); return }
        if let t = toolPress, hypot(pointer.x - t.start.x, pointer.y - t.start.y) > 5 { cancel(\.holdWork) }
        guard var p = press else { return }
        if !p.spinning, hypot(pointer.x - p.start.x, pointer.y - p.start.y) > 5 { p.spinning = true; cancel(\.holdWork) }
        if p.spinning { rotTarget = p.rot + angle - p.angle; bound() }
        press = p
        if p.spinning, distance > R + 38, let id = p.id { press = nil; dragOff(id, event) }
        wake()
    }
    override func mouseUp(with event: NSEvent) {
        cancel(\.holdWork)
        if let m = moving { press = nil; pointerMoved(to: pointerLocation()); drop(m); return }
        if let t = movingTool { toolPress = nil; pointerMoved(to: pointerLocation()); drop(t); return }
        if let t = toolPress { toolPress = nil; pointerMoved(to: pointerLocation()); if toolUnderPointer === t.tool { run(t.tool) }; return }
        let p = press; press = nil; pointerMoved(to: pointerLocation()); guard let p else { return }
        if p.spinning { snap() } else if let s = states.first(where: { $0.pin.id == p.id }) { launch(s) }
    }

    // MARK: - Moving pins and tools

    /// Holding a pin lifts it out of its slot; the others keep the slot open as it moves.
    private func pickUp(_ id: String) {
        guard let p = press, !p.spinning, let i = states.firstIndex(where: { $0.pin.id == id }) else { return }
        moving = states.remove(at: i); moveSlot = i; focused = nil; tap()
    }
    private func pickUp(_ t: ToolState) {
        guard toolPress?.tool === t, tools.count > 1, let i = tools.firstIndex(where: { $0 === t }) else { return }
        tools.remove(at: i); movingTool = t; toolSlot = i; hoveredTool = nil; tap()
    }
    /// The open slot nearest the pointer.
    private func follow() {
        if moving != nil { moveSlot = Int(min(Double(states.count), max(0, ((angle - first - rot.x) / step).rounded()))) }
        if movingTool != nil {
            let n = Double(tools.count), spacing = min(41, 140 / max(1, n))
            toolSlot = Int(min(n, max(0, (angle / spacing + n / 2).rounded())))
        }
    }
    private func drop(_ s: PinState) {
        let at = min(moveSlot, states.count), from = s.position; moving = nil
        states.insert(s, at: at); s.angle = angle
        let p = place(angle, pinR); s.offset = CGVector(dx: from.x - p.x, dy: from.y - p.y); s.kick.v = -5
        save(); tap(); snap()
    }
    private func drop(_ t: ToolState) {
        tools.insert(t, at: min(toolSlot, tools.count)); movingTool = nil; t.kick.v = -5; t.layer.zPosition = 0; tap()
        Store.shared.reorder(tools.map(\.tool)); wake()
    }

    private func launch(_ s: PinState) {
        s.kick.v = -7; if !still { ripple = (s.position.x, s.position.y, 0) }; tap()
        guard FileManager.default.fileExists(atPath: s.pin.path) else { say(s.pin.title + " is missing. Drag it off to remove it"); return }
        openItem(URL(fileURLWithPath: s.pin.path))
        after(\.leaveWork, 0.26) { [weak self] in self?.setOpen(false) }; wake()
    }

    // MARK: - Tools

    private func toolAngle(_ i: Int) -> Double {
        let n = tools.count + (movingTool == nil ? 0 : 1), j = movingTool != nil && i >= toolSlot ? i + 1 : i
        return (Double(j) - Double(n - 1) / 2) * min(41, 140 / Double(max(1, n - 1)))
    }
    private var toolUnderPointer: ToolState? {
        guard wantsOpen, dragPoint == nil, !draggingOwnPin, !isMoving, press?.spinning != true, distance > 40, distance < 102 else { return nil }
        return tools.enumerated().min { abs(toolAngle($0.offset) - angle) < abs(toolAngle($1.offset) - angle) }?.element
    }
    private func run(_ s: ToolState) {
        s.kick.v = -7; tap(); wake(); if let runTool { runTool(s.tool); return }
        switch s.tool {
        case .screenshot:
            // Out of the way first, so the ring isn't in the picture.
            after(\.leaveWork, 0.12) { [weak self] in self?.setOpen(false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { WheelTool.openScreenshot() }
        case .keyboardLight: setLight(KeyboardLight.shared.level > 0.01 ? 0 : 0.5)
        case .quitOthers: offerToQuit()
        case .emptyTrash: Task { await self.offerToEmptyTrash() }
        case .muteMic: toggleMute(.mic, "Microphone")
        case .muteSound: toggleMute(.sound, "Sound")
        case .ejectDrives:
            let drives = WheelTool.externalDrives(); if !drives.isEmpty { say("Ejecting…") }
            Task { let result = await WheelTool.eject(drives); self.say(result) }
        case .lockScreen:
            after(\.leaveWork, 0.12) { [weak self] in self?.setOpen(false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { if !WheelTool.lock() { self.say("Couldn't lock the screen") } }
        }
    }
    private func setLight(_ level: Double) {
        let level = min(1, max(0, level)); KeyboardLight.shared.level = level
        say(level < 0.005 ? "Keyboard light off" : "Keyboard light \(Int((level * 100).rounded()))%"); refreshLight(level)
    }
    func refreshTools() {
        refreshLight(); for s in tools { if s.tool == .muteMic { s.setLit(AudioMute.mic.isMuted) } else if s.tool == .muteSound { s.setLit(AudioMute.sound.isMuted) } }
    }
    private func toggleMute(_ audio: AudioMute, _ name: String) {
        let mute = !audio.isMuted; say(audio.set(mute) ? "\(name) \(mute ? "muted" : "on")" : "This \(name.lowercased()) can't be muted here"); refreshTools()
    }
    /// Asks first: emptying the Trash can't be undone.
    private func offerToEmptyTrash() async {
        do {
            let n = try await Trash.count(); guard n > 0 else { say("Trash is already empty"); return }
            setOpen(true)
            say("Delete \(n) item\(n == 1 ? "" : "s") for good?", action: "Empty", undo: { [weak self] in
                self?.say("Emptying…"); Task { do { try await Trash.empty(); self?.say("Trash emptied") } catch { self?.trashFailed(error) } }
            })
        } catch { trashFailed(error) }
    }
    private func trashFailed(_ error: Error) {
        guard case Trash.Failure.notAllowed = error else { say("Finder couldn't empty the Trash"); return }
        setOpen(true)
        say("Allow control of Finder", action: "Settings", undo: { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!) })
    }
    func refreshLight(_ level: Double? = nil) { tools.first { $0.tool == .keyboardLight }?.setLit((level ?? KeyboardLight.shared.level) > 0.005) }
    /// Asks first. Apps quit the normal way, so any with unsaved work still ask about it themselves.
    private func offerToQuit() {
        let (apps, front) = WheelTool.backgroundApps()
        guard !apps.isEmpty else { say("No background apps open"); return }
        say("Quit \(apps.count) app\(apps.count == 1 ? "" : "s")" + (front.map { ", keep \($0)?" } ?? "?"), action: "Quit", undo: { [weak self] in apps.forEach { $0.terminate() }; self?.closeSoon(0.2) })
    }
    func say(_ text: String, action: String = "Undo", undo: (() -> Void)? = nil) {
        message = (text, action, undo); after(\.messageWork, undo == nil ? 2 : 4.5) { [weak self] in self?.message = nil; if undo != nil { self?.closeSoon(0.3) } }; wake()
    }

    // MARK: - Pinning

    private func save() { Store.shared.pins = states.map(\.pin) }
    /// Adds a new app after the last app, and anything else at the end. With `reorder` (a pin dragged
    /// around the ring) it goes exactly where it was dropped.
    func add(_ pin: Pin, at a: Double = 0, from point: CGPoint? = nil, reorder: Bool = false) {
        if let i = states.firstIndex(where: { $0.pin == pin }) { take(i) }
        let s = PinState(pin, scale: window?.backingScaleFactor ?? 2); pinHost.addSublayer(s.layer)
        let i = slot(for: pin, at: reorder ? a : nil)
        states.insert(s, at: i); s.angle = a; reveal(i)
        if let point { let p = place(a, pinR); s.offset = CGVector(dx: point.x - p.x, dy: point.y - p.y); if !still { ripple = (point.x, point.y, 0) } }
        save(); tap(); wake()
    }
    private func slot(for pin: Pin, at a: Double?) -> Int {
        if let a { return states.firstIndex { ($0.angle ?? 0) > a } ?? states.count }
        return pin.isApp ? (states.lastIndex { $0.pin.isApp }.map { $0 + 1 } ?? 0) : states.count
    }
    /// Works out where a dragged item will land, opens a gap there and scrolls to it.
    private func planLanding(_ sender: NSDraggingInfo) {
        guard let dragPoint, polar(dragPoint).0 < R + 38 else { landing = nil; return }
        if let lifted { landing = slot(for: lifted.pin, at: polar(dragPoint).1); return }
        guard landing == nil, let url = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first else { return }
        let i = slot(for: Pin(path: url.path), at: nil); landing = i; reveal(min(i, max(0, states.count - 1)))
    }
    func remove(_ pin: Pin) { if let i = states.firstIndex(where: { $0.pin == pin }) { take(i); save(); wake() } }
    func contains(_ pin: Pin) -> Bool { states.contains { $0.pin == pin } }
    private func take(_ i: Int) {
        states.remove(at: i).layer.removeFromSuperlayer(); focused = nil
        bound()
    }

    private func dragOff(_ id: String, _ event: NSEvent) {
        guard let i = states.firstIndex(where: { $0.pin.id == id }), let data = try? JSONEncoder().encode(states[i].pin) else { return }
        let pin = lift(i), item = NSPasteboardItem(); item.setData(data, forType: Self.pinType)
        let drag = NSDraggingItem(pasteboardWriter: item), at = convert(event.locationInWindow, from: nil)
        drag.setDraggingFrame(NSRect(x: at.x - 36, y: at.y - 36, width: 72, height: 72), contents: pin.image())
        beginDraggingSession(with: [drag], event: event, source: self).animatesToStartingPositionsOnCancelOrFail = false
    }
    private var lifted: (pin: Pin, index: Int)?
    /// Takes a pin off the ring for the length of a drag.
    @discardableResult func lift(_ i: Int) -> Pin {
        let pin = states[i].pin; lifted = (pin, i); draggingOwnPin = true; take(i); save(); cancel(\.closeWork); tap(); return pin
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { context == .withinApplication ? .move : [] }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) { dragEnded(operation) }
    /// Dropped anywhere but the ring, the pin is gone, with a few seconds to undo.
    func dragEnded(_ operation: NSDragOperation) {
        draggingOwnPin = false; dragPoint = nil; landing = nil; defer { lifted = nil; pointerMoved(to: pointerLocation()) }
        guard operation == [], let lifted else { return }
        say(lifted.pin.title + " removed", undo: { [weak self] in
            guard let self else { return }
            let s = PinState(lifted.pin, scale: window?.backingScaleFactor ?? 2); pinHost.addSublayer(s.layer)
            let i = min(lifted.index, states.count); states.insert(s, at: i); reveal(i); save(); closeSoon(1.2)
        })
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let p = convert(sender.draggingLocation, from: nil); dragPoint = designPoint(p)
        planLanding(sender)
        cancel(\.closeWork); wake()
        guard polar(dragPoint!).0 < R + 38 else { return [] }
        let mask = sender.draggingSourceOperationMask
        return mask.contains(.move) && draggingOwnPin ? .move : mask.contains(.generic) ? .generic : mask.contains(.link) ? .link : .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { dragPoint = nil; landing = nil; closeSoon(0.6); wake() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let p = dragPoint else { return false }; dragPoint = nil; landing = nil
        let a = min(78, max(-78, polar(p).1)), board = sender.draggingPasteboard
        if let data = board.data(forType: Self.pinType), let pin = try? JSONDecoder().decode(Pin.self, from: data) { add(pin, at: a, from: p, reorder: true); return true }
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        urls.forEach { add(Pin(path: $0.path), at: a, from: p) }
        if let first = urls.first { say(urls.count == 1 ? Pin(path: first.path).title + " pinned" : "\(urls.count) items pinned") }
        return !urls.isEmpty
    }

    // MARK: - Animation

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime(), dt = last == 0 ? 1.0 / 60 : min(0.032, now - last); last = now
        advance(dt)
        if now > awakeUntil, press == nil, dragPoint == nil, !isMoving {
            link.isPaused = true
            // Spare buffers go after a longer rest, so passing near the edge doesn't keep remaking them.
            spareWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { if self?.link?.isPaused == true { self?.renderer.releaseSpares() } }
            }
            spareWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: work)
        }
    }

    private func advance(_ dt: Double) {
        let still = still; func ease(_ r: Double) -> Double { still ? 1 : 1 - exp(-r * dt) }
        open.step(to: wantsOpen ? 1 : 0, wantsOpen ? 190 : 260, wantsOpen ? 19 : 33, dt, still: still); open.x = max(0, open.x)
        rot.step(to: rotTarget, 260, 27, dt, still: still)
        let turned = rot.x - previousRot; previousRot = rot.x
        let d = Int((rot.x / step).rounded()); if d != detent { detent = d; if wantsOpen { tap() } }
        let gapAngle = dragPoint.map(polar).flatMap { $0.0 < R + 38 ? $0.1 : nil }
        let over = wantsOpen && gapAngle == nil && !draggingOwnPin && !isMoving && distance > 112 && distance < R + 46
        if over { pointerAngle = angle }
        hoveredTool = toolUnderPointer
        hover.step(to: over ? 1 : 0, 220, 28, dt, still: still)
        var best: PinState?, bestDistance = 999.0
        for (i, s) in states.enumerated() {
            let t = target(i); var a = (s.angle ?? t) + (s.angle == nil ? 0 : turned)
            a += (t - a) * ease(13); s.angle = a
            let m = abs(a - pointerAngle); if m < bestDistance { bestDistance = m; best = s }
        }
        if !over { best = nil }

        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        for (i, s) in states.enumerated() {
            let a0 = s.angle ?? 0, delay = 0.3 * min(1, abs(a0) / 90), p = max(0, (open.x - delay) / (1 - delay))
            let m = exp(-pow((a0 - pointerAngle) / 17, 2)) * hover.x
            s.gap += ((gapAngle == nil ? 0 : landing.map { i >= $0 ? 13.0 : -13.0 } ?? 0) - s.gap) * ease(15); s.kick.step(to: 0, 420, 17, dt, still: still)
            let a = a0 + hover.x * 6 * tanh((a0 - pointerAngle) / 16) + s.gap - (1 - min(1, p)) * 46
            var q = place(a, pinR * p + 7 * m); s.offset.dx *= 1 - ease(12); s.offset.dy *= 1 - ease(12); q.x += s.offset.dx; q.y += s.offset.dy
            s.position = q; s.layer.position = viewPoint(q)
            let k = max(0.01, 0.35 + 0.65 * p + 0.3 * m + s.kick.x); s.layer.transform = CATransform3DMakeScale(k * Z, k * Z, 1)
            s.layer.opacity = Float(min(1, max(0, p * 1.7 - 0.5)) * min(1, max(0, (99 - abs(a)) / 10))); s.layer.zPosition = m
        }
        for (i, s) in tools.enumerated() {
            s.kick.step(to: 0, 420, 17, dt, still: still); s.grow.step(to: s === hoveredTool ? 1 : 0, 300, 24, dt, still: still)
            let p = max(0, (open.x - 0.25) / 0.75), q = place(toolAngle(i) + (1 - min(1, p)) * 60, toolR * p); s.position = q
            let k = max(0.01, (0.35 + 0.65 * p) * (0.72 + 0.15 * s.grow.x) + s.kick.x * 0.6)
            s.layer.position = viewPoint(q); s.layer.transform = CATransform3DMakeScale(k * Z, k * Z, 1); s.layer.opacity = Float(min(1, max(0, p * 1.7 - 0.5)))
        }
        // A held pin or tool rides under the pointer, a little larger. Near either end of a long ring, the ring scrolls on.
        if let m = moving {
            if slots > shownPins, abs(angle) > 70 { rotTarget += (angle > 0 ? -90 : 90) * dt; bound(); follow() }
            m.kick.step(to: 0, 420, 17, dt, still: still); m.position = pointer; m.layer.position = viewPoint(pointer)
            let k = (1.15 + m.kick.x) * Z; m.layer.transform = CATransform3DMakeScale(k, k, 1); m.layer.opacity = 1; m.layer.zPosition = 5
        }
        if let t = movingTool {
            t.position = pointer; t.layer.position = viewPoint(pointer)
            let k = 0.95 * Z; t.layer.transform = CATransform3DMakeScale(k, k, 1); t.layer.opacity = 1; t.layer.zPosition = 5
        }
        if let best {
            focused = best; let dx = W - best.position.x, dy = best.position.y - CY, f = (open.x > 0.05 ? 203 : 60) / max(1, hypot(dx, dy))
            focusX.step(to: W - dx * f, 380, 31, dt, still: still); focusY.step(to: CY + dy * f, 380, 31, dt, still: still)
        }
        focusR.step(to: best != nil && open.x > 0.55 ? 60 : -30, 240, 22, dt, still: still)
        let reach = wantsOpen || hidesHandle ? 0 : min(1, max(0, 1 - hypot(max(0, W - pointer.x), max(0, abs(pointer.y - CY) - edgeHalf)) / 240))
        near.step(to: reach, 200, 22, dt, still: still); if reach > 0 { nearY = min(CY + edgeHalf - 8, max(CY - edgeHalf + 8, pointer.y)) }
        if var r = ripple { r.t += dt; ripple = r.t > 0.75 ? nil : r }
        layoutPill()

        var u = GlassUniforms(); u.size = SIMD2(Float(W), Float(H)); u.open = Float(open.x); u.dark = isDark ? 1 : 0; u.rot = Float(rot.x * .pi / 180)
        u.focus = SIMD4(Float(focusX.x), Float(focusY.x), focusR.x < -12 ? -400 : Float(focusR.x), Store.shared.floating ? 1 : 0)
        // The resting strip bulges to about 1.4 times its depth as the pointer comes close (it was 3.3).
        u.near = SIMD4(Float(nearY), near.x < 0.02 ? -400 : Float(-26 + 41 * near.x), Float(edgeHalf), onLeft ? 1 : 0)
        u.glass = Store.shared.style.lens; u.look = Store.shared.style.face
        let sun = min(0.2, max(-1, -0.35 + (pointer.x - W) / 900 * 0.6)); u.light = SIMD2(Float(onLeft ? -sun : sun), -0.85)
        if let r = ripple { u.ripple = SIMD4(Float(r.x), Float(r.y), Float(r.t * 520), Float(pow(1 - r.t / 0.75, 2))) }
        let resting = !wantsOpen && open.x < 0.004
        glass.root.isHidden = resting && hidesHandle
        let rest = Store.shared.edgeLook.opacity, tall = min(H, (edgeHalf + 54) * 2)
        glass.setOpacity(Float(rest + (1 - rest) * min(1, max(open.x * 4, near.x))))
        glass.focus(on: resting ? CGRect(x: onLeft ? 0 : (W - 60) * Z, y: (CY - tall / 2) * Z, width: 60 * Z, height: tall * Z) : CGRect(origin: .zero, size: Self.size))
        if !glass.root.isHidden, let frame = renderer.render(u) { glass.show(frame) }
    }

    var undoPoint: CGPoint? { message?.undo == nil ? nil : designPoint(CGPoint(x: pill.frame.midX, y: pill.frame.midY)) }
    func toolPoint(_ t: WheelTool) -> CGPoint? { tools.first { $0.tool == t }?.position }
    func pinPoint(_ pin: Pin) -> CGPoint? { states.first { $0.pin == pin }?.position }
    /// The pin's icon as the ring shows it, for the self-test.
    func pinContents(_ pin: Pin) -> AnyObject? { states.first { $0.pin == pin }?.layer.contents as AnyObject? }
    var isHolding: Bool { isMoving }
    var debug: (open: Double, rot: Double, target: Double, focused: String, paused: Bool, pins: Int) { (open.x, rot.x, rotTarget, focused?.pin.title ?? "-", link?.isPaused ?? false, states.count) }

    /// How far the glass reaches from the screen edge at the height of `p`, swell included.
    private func ringReach(_ p: CGPoint) -> Double {
        if Store.shared.floating { // no glass to touch, so stop just short of the icons
            if hoveredTool == nil, let s = focused { return W - p.x + 29 * s.layer.transform.m11 / Z + 5 }
            let y = p.y - CY; return sqrt(max(0, 214 * 214 - y * y))
        }
        let y = p.y - CY, ring = sqrt(max(0, 233 * 233 - y * y)); guard hoveredTool == nil else { return ring }
        let dy = p.y - focusY.x; return max(ring, W - focusX.x + sqrt(max(0, focusR.x * focusR.x - dy * dy)))
    }

    private func layoutPill() {
        let hoverTitle = hoveredTool.map { $0.tool.label(lit: $0.lit) } ?? (hover.x > 0.5 ? focused?.pin.title : nil), note = message, hint = states.isEmpty && wantsOpen && dragPoint == nil ? "Drag an app or folder here" : nil
        guard let title = note?.text ?? hoverTitle ?? hint else { pill.opacity = max(0, pill.opacity - 0.12); return }
        let ink = isDark ? NSColor(white: 1, alpha: 0.95) : NSColor(white: 0, alpha: 0.88)
        let text = NSMutableAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: ink])
        if note?.undo != nil { text.append(NSAttributedString(string: "   " + (note?.action ?? ""), attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: ink])) }
        if note == nil, hoverTitle != nil, let at = hoveredTool?.position ?? focused?.position {
            pill.show(text, at: viewPoint(CGPoint(x: W - ringReach(at) - 1, y: at.y)), tail: true, onLeft: onLeft)
        } else {
            pill.show(text, at: viewPoint(CGPoint(x: W - 28 - 236 * min(1, open.x), y: CY)), tail: false, onLeft: onLeft)
        }
        pill.opacity = note != nil ? 1 : Float(min(1, max(0, (open.x - 0.75) * 5)))
    }
}
