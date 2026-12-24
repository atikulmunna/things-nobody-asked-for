import AppKit

/// Development aid, off unless `GLASSRING_PREVIEW=<image>` is set. Shows the image behind the ring,
/// uses throwaway settings, ignores the real pointer and never opens anything.
///   GLASSRING_POINTER=x,y   hold the ring open with the pointer there (design units from the top left)
///   GLASSRING_STYLE=light   or dark
///   GLASSRING_GLASS=waterdrop, GLASSRING_LENGTH=long, GLASSRING_LEFT=1, GLASSRING_FLOAT=1   try settings
///   GLASSRING_TOOLS=muteMic,emptyTrash   the tools to show
///   GLASSRING_EMPTY=1       start without pins
///   GLASSRING_LIT=1         show the keyboard light as on
///   GLASSRING_SELFTEST=1    run through opening, spinning, clicking and pinning, then quit
@MainActor
enum Preview {
    private static let env = ProcessInfo.processInfo.environment
    nonisolated static let isOn = ProcessInfo.processInfo.environment["GLASSRING_PREVIEW"] != nil
    private static var window: NSWindow?

    static func scratchDefaults() -> UserDefaults {
        let name = "io.github.atikulmunna.mactoys.ring.preview", d = UserDefaults(suiteName: name)!; d.removePersistentDomain(forName: name); return d
    }

    static func start(ring: RingView, panel: NSPanel) {
        if let style = env["GLASSRING_STYLE"] { NSApp.appearance = NSAppearance(named: style == "dark" ? .darkAqua : .aqua) }
        let store = Store.shared
        if let v = env["GLASSRING_GLASS"].flatMap(GlassStyle.init) { store.style = v }
        if let v = env["GLASSRING_LENGTH"].flatMap(EdgeLength.init) { store.edgeLength = v }
        if env["GLASSRING_FLOAT"] != nil { store.floating = true }
        if env["GLASSRING_LEFT"] != nil { store.onLeft = true }
        if let want = env["GLASSRING_TOOLS"]?.split(separator: ",").compactMap({ WheelTool(rawValue: String($0)) }), let keep = want.first {
            store.tools.filter { $0 != keep }.forEach(store.toggle); (want + store.tools.filter { !want.contains($0) }).filter { store.tools.contains($0) != want.contains($0) }.forEach(store.toggle)
        }
        let w = NSWindow(contentRect: panel.frame, styleMask: .borderless, backing: .buffered, defer: false), v = NSView()
        v.wantsLayer = true; v.layer?.contents = env["GLASSRING_PREVIEW"].flatMap { NSImage(contentsOfFile: $0) }; w.contentView = v
        w.level = NSWindow.Level(rawValue: panel.level.rawValue - 1); w.orderFrontRegardless(); panel.orderFrontRegardless(); window = w
        ring.pressedButtons = { 0 }
        func move(_ x: Double, _ y: Double) { let p = panel.convertPoint(toScreen: ring.viewPoint(CGPoint(x: x, y: y))); ring.pointerLocation = { p }; ring.pointerMoved(to: p) }
        move(20, 40)
        if env["GLASSRING_EMPTY"] != nil { while let p = Store.shared.pins.first { ring.remove(p) } }
        let p = (env["GLASSRING_POINTER"] ?? "").split(separator: ",").compactMap { Double($0) }
        if p.count == 2 { ring.setOpen(true); move(p[0], p[1]); if env["GLASSRING_LIT"] != nil { ring.refreshLight(0.5) } }
        // Captures wait for this, so they can't catch the screen before the test window covers it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if w.occlusionState.contains(.visible) { FileHandle.standardError.write(Data("preview ready\n".utf8)) } }
        if env["GLASSRING_SELFTEST"] != nil { Task { await selfTest(ring, panel, move) } }
    }

    private static func selfTest(_ ring: RingView, _ panel: NSPanel, _ move: (Double, Double) -> Void) async {
        var failures = 0
        func check(_ name: String, _ ok: Bool) { if !ok { failures += 1 }; print((ok ? "ok    " : "FAIL  ") + name, ok ? "" : "\(ring.debug)") }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func click(_ x: Double, _ y: Double) {
            move(x, y)
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: 720 - y), modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                if t == .leftMouseDown { ring.mouseDown(with: e) } else { ring.mouseUp(with: e) }
            }
        }
        func mouse(_ t: NSEvent.EventType, _ p: CGPoint) {
            move(p.x, p.y)
            let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: p.x, y: 720 - p.y), modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            switch t { case .leftMouseDown: ring.mouseDown(with: e); case .leftMouseDragged: ring.mouseDragged(with: e); default: ring.mouseUp(with: e) }
        }
        func scroll(_ d: Int32) { if let c = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: d, wheel2: 0, wheel3: 0), let e = NSEvent(cgEvent: c) { ring.scrollWheel(with: e) } }
        func sorted() -> Bool { let p = Store.shared.pins; return p == p.filter(\.isApp) + p.filter { !$0.isApp } }
        var opened: [String] = [], ran: [WheelTool] = []; ring.openItem = { opened.append($0.lastPathComponent) }; ring.runTool = { ran.append($0) }
        let apps = ["Chess", "Maps", "Notes", "Calculator", "Clock"].map { Pin(path: "/System/Applications/\($0).app") }, folders = ["/Library", "/Users", "/System"].map(Pin.init(path:))
        while let p = Store.shared.pins.first { ring.remove(p) }
        for (a, b) in zip(apps, folders) { ring.add(b); ring.add(a) }; apps[3...].forEach { ring.add($0) }
        check("apps first, then folders, each in the order added", Store.shared.pins == apps + folders)
        await wait(1.6); check("rests closed and idle", ring.debug.open < 0.01 && ring.debug.paused && panel.ignoresMouseEvents)
        move(599, 220); await wait(0.9); check("stays shut past the end of the visible edge", !ring.wantsOpen)
        move(599, 300); await wait(0.05); check("waits for the open delay", !ring.wantsOpen)
        move(300, 360); await wait(0.25); check("a quick brush of the edge does not open it", !ring.wantsOpen)
        move(599, 270); await wait(0.9); check("opens near the end of the visible edge", ring.wantsOpen && abs(ring.debug.open - 1) < 0.02)
        let top = (x: 600 - 176 * cos(78 * Double.pi / 180), y: 360 - 176 * sin(78 * Double.pi / 180))
        move(top.x, top.y); await wait(0.4); check("the first app is at the top", ring.debug.focused == apps[0].title && !panel.ignoresMouseEvents)
        scroll(-90); scroll(-90); await wait(0.7); check("scrolling reveals the last pin and stops there", abs(ring.debug.target + 26) < 0.01 && ring.debug.focused == apps[1].title)
        click(top.x, top.y); await wait(0.1); move(top.x + 3, top.y + 4); await wait(0.5); check("a click opens the pin and closes the ring, even if the pointer moves", opened == ["Maps.app"] && !ring.wantsOpen)
        ring.setOpen(true); await wait(0.6)
        let store = Store.shared, usual = store.tools, extras = WheelTool.available.filter { !usual.contains($0) }
        func clickAll() async { ran = []; for t in store.tools { if let p = ring.toolPoint(t) { click(p.x, p.y); await wait(0.12) } } }
        await clickAll(); check("the five usual tools respond", ran == usual && usual.count == 5)
        store.toggle(extras[0]); check("a sixth tool is refused", store.tools == usual)
        zip(usual, extras).forEach { store.toggle($0); store.toggle($1) }; await wait(0.4); await clickAll()
        check("swapped-in tools respond, in order", ran == store.tools && ran.count == 5 && extras.allSatisfy(ran.contains))
        store.tools.forEach(store.toggle); check("the last tool can't be turned off", store.tools.count == 1); usual.forEach { if !store.tools.contains($0) { store.toggle($0) } }
        store.tools.filter { !usual.contains($0) }.forEach(store.toggle); usual.forEach { if !store.tools.contains($0) { store.toggle($0) } }
        check("the usual tools come back", Set(store.tools) == Set(usual)); store.reorder(usual); await wait(0.3); check("tools leave the ring open", ring.wantsOpen)
        move(530, 200)
        let drag = FakeDrag(window: panel, at: ring.viewPoint(CGPoint(x: 424, y: 360))), extra = Pin(path: "/System/Applications/Stocks.app")
        drag.draggingPasteboard.clearContents(); drag.draggingPasteboard.writeObjects([URL(fileURLWithPath: extra.path) as NSURL])
        check("offers to take a dragged file", ring.draggingEntered(drag) != []); await wait(0.3)
        check("a dropped app lands after the last app", ring.performDragOperation(drag) && Store.shared.pins == apps + [extra] + folders)
        let far = FakeDrag(window: panel, at: ring.viewPoint(CGPoint(x: 47, y: 38))); check("ignores a drop away from the ring", ring.draggingUpdated(far) == []); ring.draggingExited(far)
        let before = Store.shared.pins; ring.lift(5); ring.dragEnded([]); await wait(0.5); check("dragging a pin off removes it", ring.wantsOpen && !Store.shared.pins.contains(extra))
        if let u = ring.undoPoint { click(u.x, u.y) }; check("Undo puts it back where it was", Store.shared.pins == before)
        ring.add(folders[0], at: -78, reorder: true); check("a pin dropped on the ring goes exactly there, even a folder among the apps", Store.shared.pins.firstIndex(of: folders[0])! < apps.count)
        ring.add(folders[0]); check("pinning something twice only moves it", ring.debug.pins == before.count && sorted())
        // Hold, then drag: pins and tools move to where they're dropped; a quick drag still spins.
        ring.setOpen(true); scroll(90); scroll(90); scroll(90); await wait(0.8)
        let order = Store.shared.pins
        if let a = ring.pinPoint(order[0]), let b = ring.pinPoint(order[2]) {
            mouse(.leftMouseDown, a); mouse(.leftMouseDragged, CGPoint(x: a.x + 30, y: a.y + 40)); await wait(0.5)
            check("a quick drag spins instead of picking up", !ring.isHolding); mouse(.leftMouseUp, a); await wait(0.4)
            mouse(.leftMouseDown, a); await wait(0.5); check("holding a pin picks it up", ring.isHolding)
            mouse(.leftMouseDragged, CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)); await wait(0.15); mouse(.leftMouseDragged, b); await wait(0.3); mouse(.leftMouseUp, b); await wait(0.5)
            check("dropping it moves it there (\(Store.shared.pins.firstIndex(of: order[0]) ?? -1))", Store.shared.pins.firstIndex(of: order[0]) == 2 && Set(Store.shared.pins) == Set(order) && opened.count == 1 && !ring.isHolding)
        } else { check("finds the pins to move", false) }
        let wheel = store.tools; ran = []
        if let a = ring.toolPoint(wheel[0]), let b = ring.toolPoint(wheel[2]) {
            mouse(.leftMouseDown, a); await wait(0.5); check("holding a tool picks it up", ring.isHolding)
            mouse(.leftMouseDragged, b); await wait(0.3); mouse(.leftMouseUp, b); await wait(0.4)
            check("dropping it rearranges the wheel without running it", store.tools.firstIndex(of: wheel[0]) == 2 && Set(store.tools) == Set(wheel) && ran.isEmpty)
            store.reorder(wheel); await wait(0.3)
        } else { check("finds the tools to move", false) }
        // A folder coloured after it was pinned shows its colour the next time the ring opens.
        let tinted = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Glass Ring colour test", isDirectory: true)
        try? FileManager.default.removeItem(at: tinted); try? FileManager.default.createDirectory(at: tinted, withIntermediateDirectories: true)
        let folderPin = Pin(path: tinted.path); ring.add(folderPin); ring.setOpen(true); await wait(0.4)
        let plain = ring.pinContents(folderPin)
        // Finder's own bytes for a yellow folder tagged Yellow with a chart symbol.
        let yellow: [(String, [UInt8])] = [
            ("com.apple.FinderInfo", [0, 0, 0, 0, 0, 0, 0, 0, 0x04, 0x0A] + [UInt8](repeating: 0, count: 22)),
            ("com.apple.icon.folder#S", Array(#"{"sym":"chart.bar.xaxis.ascending"}"#.utf8)),
            ("com.apple.metadata:_kMDItemUserTags", [UInt8]((try? PropertyListSerialization.data(fromPropertyList: ["Yellow\n5"], format: .binary, options: 0)) ?? Data())),
        ]
        for (name, bytes) in yellow { _ = setxattr(tinted.path, name, bytes, bytes.count, 0, 0) }
        ring.setOpen(false); await wait(0.3); ring.setOpen(true); await wait(0.4)
        let coloured = ring.pinContents(folderPin)
        check("a folder coloured after pinning is redrawn when the ring opens", plain != nil && coloured != nil && plain !== coloured)
        ring.setOpen(false); await wait(0.3); ring.setOpen(true); await wait(0.4)
        check("an unchanged pin is not redrawn", ring.pinContents(folderPin) === coloured)
        ring.remove(folderPin); try? FileManager.default.removeItem(at: tinted)
        while let p = Store.shared.pins.first { ring.remove(p) }; await wait(0.3); check("survives having no pins", ring.wantsOpen && ring.debug.pins == 0)
        ring.add(apps[0]); check("pins into an empty ring", ring.debug.pins == 1)
        ring.runTool = nil
        if KeyboardLight.shared.isAvailable, let p = ring.toolPoint(.keyboardLight) {
            let old = KeyboardLight.shared.level; KeyboardLight.shared.level = 0; await wait(0.3); click(p.x, p.y); await wait(0.5); let mid = KeyboardLight.shared.level
            scroll(50); await wait(0.5); let up = KeyboardLight.shared.level; click(p.x, p.y); await wait(0.5); let off = KeyboardLight.shared.level; KeyboardLight.shared.level = old
            check("keyboard light starts at half (\(mid)), scrolls (\(up)) and turns off (\(off))", abs(mid - 0.5) < 0.03 && up > mid + 0.1 && off < 0.02)
        }
        zip(usual, extras).forEach { store.toggle($0); store.toggle($1) }; await wait(0.4)
        for (t, audio) in [(WheelTool.muteMic, AudioMute.mic), (.muteSound, .sound)] { // half a second each, then put back; left alone while something is using it
            guard !audio.isInUse, let p = ring.toolPoint(t) else { print("skip  \(t.title): in use"); continue }
            let old = audio.isMuted; click(p.x, p.y); await wait(0.25); let first = audio.isMuted; click(p.x, p.y); await wait(0.25); let second = audio.isMuted
            _ = audio.set(old); check("\(t.title) toggles and is put back", first == !old && second == old && audio.isMuted == old)
        }
        var lines: [String] = [], count = "3"; Trash.finder = { lines.append($0); return count } // a stand-in: the real Trash is never touched
        if let p = ring.toolPoint(.emptyTrash) {
            click(p.x, p.y); await wait(0.3); check("emptying the Trash asks first", ring.undoPoint != nil && !lines.contains("empty trash"))
            if let u = ring.undoPoint { click(u.x, u.y) }; await wait(0.3); check("and empties it once confirmed", lines.filter { $0 == "empty trash" }.count == 1)
            count = "0"; lines = []; click(p.x, p.y); await wait(0.3); check("an empty Trash has nothing to confirm", ring.undoPoint == nil && lines.count == 1)
        }
        for t in extras where store.tools.contains(t) { store.toggle(t) }; usual.forEach { if !store.tools.contains($0) { store.toggle($0) } }
        await wait(2); move(20, 40); await wait(2.4); check("closes when the pointer leaves, then idles", !ring.wantsOpen && ring.debug.paused)
        for (length, y, opens) in [(EdgeLength.short, 540.0, false), (.full, 540.0, true)] {
            Store.shared.edgeLength = length; move(599, y); await wait(0.4); check("\(length.title.lowercased()) edge \(opens ? "opens" : "stays shut") far from the middle", ring.wantsOpen == opens)
            ring.setOpen(false); move(20, 40); await wait(0.5)
        }
        if let image = env["GLASSRING_EJECT"] { // a throwaway disk image; real drives are never touched
            let mine = WheelTool.externalDrives().filter { $0.lastPathComponent == image }; check("finds the test disk image", mine.count == 1)
            let result = await WheelTool.eject(mine); check("ejects it (\(result))", result == "\(image) ejected" && !WheelTool.externalDrives().contains { $0.lastPathComponent == image })
        }
        // Last, and never confirmed: this would really quit the apps that are open.
        ring.setOpen(true); await wait(0.6); if let p = ring.toolPoint(.quitOthers) { click(p.x, p.y) }
        check("quitting background apps asks first (\(WheelTool.backgroundApps().apps.count) open)", ring.undoPoint != nil || WheelTool.backgroundApps().apps.isEmpty)
        print(failures == 0 ? "all passed" : "\(failures) failed"); exit(failures == 0 ? 0 : 1)
    }
}

/// Stands in for a Finder drag in the self-test.
private final class FakeDrag: NSObject, NSDraggingInfo {
    let draggingDestinationWindow: NSWindow?, draggingLocation: NSPoint
    let draggingPasteboard = NSPasteboard(name: NSPasteboard.Name("io.github.atikulmunna.mactoys.ring.selftest"))
    init(window: NSWindow, at point: NSPoint) { draggingDestinationWindow = window; draggingLocation = point }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .generic, .link] }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
