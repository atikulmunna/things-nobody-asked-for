import AppKit
import MacToysKit
import SwiftUI

/// Glass Ring (was GlassRing): rest the pointer on the screen edge and a glass ring of pinned apps
/// and folders opens there, with a wheel of quick actions inside it.
@MainActor
public final class RingTool: Tool {
    public let id = "ring"
    public let name = "Glass Ring"
    public let summary = "Rest the pointer on the edge of the screen for a glass ring of your apps and folders, with quick actions such as Lock Screen and Eject inside."
    public let shortcut: String? = nil
    public private(set) var isRunning = false
    public var openSettings: (() -> Void)?

    let store = Store.shared
    private(set) var ring: RingView?
    private var panel: RingPanel?
    private let fullscreen = FullscreenDetector()
    private var monitors: [Any] = [], observers: [NSObjectProtocol] = [], dragCount = 0
    /// This Mac's graphics couldn't draw the ring.
    private(set) var cantDraw = false

    public init() {}

    public func start() {
        guard !isRunning else { return }
        guard let ring = RingView(scale: NSScreen.main?.backingScaleFactor ?? 2) else {
            cantDraw = true
            NSLog("macToys: Glass Ring can't start, this Mac's graphics can't draw the ring")
            return
        }
        isRunning = true; cantDraw = false
        let panel = RingPanel()
        self.ring = ring; self.panel = panel
        panel.contentView = ring; place(); panel.orderFrontRegardless()
        store.onTools = { [weak ring] in ring?.toolsChanged() }
        store.onPlace = { [weak self] in self?.place(); self?.ring?.sideChanged() }
        store.onLook = { [weak ring] in ring?.applyLook() }
        fullscreen.onChange = { [weak ring] in ring?.hidesHandle = $0 }; fullscreen.start()
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        })
        if Preview.isOn { Preview.start(ring: ring, panel: panel); return }
        watchPointer()
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        monitors.forEach(NSEvent.removeMonitor); monitors = []
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        fullscreen.stop(); fullscreen.onChange = nil
        store.onTools = nil; store.onPlace = nil; store.onLook = nil
        ring?.shutDown(); panel?.orderOut(nil); panel?.contentView = nil
        ring = nil; panel = nil
    }

    private func place() {
        guard let panel, let screen = NSScreen.screens.first else { return }
        let s = RingView.size
        panel.setFrame(NSRect(x: store.onLeft ? screen.frame.minX : screen.frame.maxX - s.width, y: (screen.frame.midY - s.height / 2).rounded(), width: s.width, height: s.height), display: true)
        fullscreen.setScreen(screen)
    }

    /// Pointer position only (no clicks or keys are recorded); this needs no permission.
    private func watchPointer() {
        let board = NSPasteboard(name: .drag); dragCount = board.changeCount
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp], handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let ring = self.ring else { return }
                switch event.type {
                case .leftMouseDown: self.dragCount = board.changeCount
                case .leftMouseDragged: if !ring.fileDragActive, board.changeCount != self.dragCount, board.types?.contains(.fileURL) == true { ring.fileDragActive = true }
                case .leftMouseUp: ring.fileDragActive = false; self.dragCount = board.changeCount
                default: break
                }
                ring.pointerMoved(to: NSEvent.mouseLocation)
            }
        }) { monitors.append(m) }
    }

    /// Lets you pick apps, folders or files to pin.
    func choosePins() {
        let open = NSOpenPanel(); open.canChooseDirectories = true; open.canChooseFiles = true; open.allowsMultipleSelection = true
        open.directoryURL = URL(fileURLWithPath: "/Applications"); open.prompt = "Pin"
        NSApp.activate()
        if open.runModal() == .OK { open.urls.forEach { ring?.add(Pin(path: $0.path)) } }
    }

    // MARK: Menu bar

    public func populateMenu(_ menu: NSMenu) {
        let pin = NSMenuItem(title: "Pin App or Folder…", action: #selector(choosePinsFromMenu), keyEquivalent: "")
        pin.target = self
        menu.addItem(pin)
        let side = NSMenuItem(title: "Ring on the Left Edge", action: #selector(toggleSide), keyEquivalent: "")
        side.target = self
        side.state = store.onLeft ? .on : .off
        menu.addItem(side)
    }

    @objc private func choosePinsFromMenu() { choosePins() }
    @objc private func toggleSide() { store.onLeft.toggle() }

    // MARK: Settings

    public func makeSettingsView() -> AnyView {
        guard isRunning else {
            if cantDraw {
                return AnyView(Text("This Mac’s graphics can’t draw the ring.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity))
            }
            return AnyView(ToolOffView(name: name))
        }
        return AnyView(RingSettingsView(tool: self, store: store))
    }
}

/// Transparent panel on the screen edge. It never takes focus from the app in use.
final class RingPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true; isOpaque = false; backgroundColor = .clear; hasShadow = false; isMovable = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false; ignoresMouseEvents = true; acceptsMouseMovedEvents = true; isReleasedWhenClosed = false; animationBehavior = .none
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
