import AppKit

/// Keeps a terminal panel docked to an edge of the front Xcode window (bottom, top, left or
/// right), with its own set of terminals for each project, and shows it only while Xcode is the
/// active app.
@MainActor
final class PanelController {
    private let prefs = Prefs.shared
    private let model = PanelModel()
    private let panel = TerminalPanel()
    private let content: PanelContentView
    private var theme: TerminalTheme

    /// Whether the user wants the terminal showing. It stays true while another app is in front,
    /// so the panel comes back with Xcode.
    private(set) var isOpen = false
    private var xcode: NSRunningApplication?
    private var window: XcodeWindow?

    /// Window number → path of the document Xcode shows in it ("" when it shows none).
    private var documents: [CGWindowID: String] = [:]
    private var lookupInFlight = false
    private var afterLookup: [(Bool) -> Void] = []
    private var automationDenied = false

    private struct Project {
        var tabs: [TerminalTab] = []
        var selected: UUID?
    }
    /// Terminals by project folder. Shells keep running while their project's window is in the
    /// background, and even after Xcode quits.
    private var projects: [String: Project] = [:]
    private var currentPath: String?

    private var timer: Timer?
    private var dragStartSize: CGFloat?
    private var dockTarget: PanelPosition?
    private lazy var dockPreview = DockPreviewWindow()
    private var appearanceObservation: NSKeyValueObservation?
    private var observers: [NSObjectProtocol] = []

    var hasTerminals: Bool { projects.values.contains { !$0.tabs.isEmpty } }

    init() {
        theme = Self.loadTheme()
        content = PanelContentView(model: model)
        panel.contentView = content
        content.setBackground(theme.background)
        content.position = prefs.panelPosition
        model.position = prefs.panelPosition

        model.onSelect = { [weak self] id in self?.select(id) }
        model.onClose = { [weak self] id in self?.killTab(id) }
        model.onNew = { [weak self] in self?.newTerminal() }
        model.onHide = { [weak self] in self?.close() }
        model.onToggleMaximize = { [weak self] in self?.toggleMaximize() }
        model.onMove = { [weak self] position in self?.move(to: position) }
        model.onDockDrag = { [weak self] phase in self?.dockDrag(phase) }
        model.onOpenNotice = {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
        }
        content.resizeHandle.onBegin = { [weak self] in self?.beginResize() }
        content.resizeHandle.onDrag = { [weak self] delta in self?.resize(by: delta) }
        content.resizeHandle.onEnd = { [weak self] in self?.dragStartSize = nil }

        observeWorkspace()
    }

    // MARK: Commands

    /// ⌃`: open and focus the terminal; if it already has the keyboard, hide it.
    func toggle() {
        if isOpen && panel.isVisible {
            if panel.isKeyWindow { close() } else { focusTerminal() }
        } else {
            open(focus: true)
        }
    }

    /// ⌃⇧`: another terminal in the current project.
    func newTerminal() {
        if isOpen && panel.isVisible, let path = currentPath, var project = projects[path] {
            let tab = makeTab(in: URL(fileURLWithPath: path, isDirectory: true))
            project.tabs.append(tab)
            project.selected = tab.id
            projects[path] = project
            showSelectedTab()
            focusTerminal()
        } else {
            open(focus: true, newTab: true)
        }
    }

    func open(focus: Bool, newTab: Bool = false) {
        Log.trace("open: frontmost \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none")")
        guard let app = Xcode.running else {
            Log.trace("open: Xcode isn't running")
            NSSound.beep()
            return
        }
        xcode = app
        guard Xcode.isFrontmost(app) else {
            // Never show over another app: the panel appears when Xcode next comes to the front.
            Log.trace("open: Xcode isn't in front; showing when it is")
            isOpen = true
            return
        }
        guard let front = WindowList.frontWindow(of: app.processIdentifier) else {
            Log.trace("Xcode has no window on screen")
            NSSound.beep()
            return
        }
        isOpen = true
        reloadTheme()   // picks up a theme changed in Xcode's settings
        attach(to: front, focus: focus, newTab: newTab)
        startTracking()
    }

    func close() {
        let hadKeyboard = panel.isKeyWindow
        isOpen = false
        model.maximized = false
        stopTracking()
        panel.orderOut(nil)
        // Hand the keyboard back to Xcode's editor.
        if hadKeyboard, let xcode, !Xcode.isFrontmost(xcode) { xcode.activate() }
    }

    func clearTerminal() { selectedTab?.clear() }

    var position: PanelPosition { prefs.panelPosition }

    /// Docks the panel to another edge of the Xcode window (VS Code's Panel Position).
    func move(to position: PanelPosition) {
        guard position != prefs.panelPosition else { return }
        prefs.panelPosition = position
        model.position = position
        model.maximized = false
        content.position = position
        layoutPanel(animated: true)
    }

    func killSelectedTab() {
        if let id = selectedTab?.id { killTab(id) }
    }

    /// Hangs up every shell, as quitting Terminal does.
    func hangUpAll() {
        for project in projects.values { project.tabs.forEach { $0.hangUp() } }
    }

    // MARK: Following Xcode

    /// Stops following Xcode, hides the panel and hangs up every shell (Xcode Terminal switched off).
    func shutDown() {
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach(center.removeObserver)
        observers.removeAll()
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        stopTracking()
        HotKeys.shared.isEnabled = false
        panel.orderOut(nil)
        hangUpAll()
        projects.removeAll()
        isOpen = false
    }

    /// Whether the terminal panel has the keyboard, so ⌘T, ⌘W and ⌘K go to it.
    var hasKeyboard: Bool { panel.isKeyWindow }

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.frontmostChanged(to: app) }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == Xcode.bundleID else { return }
            MainActor.assumeIsolated { self?.xcodeQuit() }
        })
        observers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        })
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.reloadTheme() } }
        }
        frontmostChanged(to: NSWorkspace.shared.frontmostApplication)
    }

    private func frontmostChanged(to app: NSRunningApplication?) {
        if app?.processIdentifier == ProcessInfo.processInfo.processIdentifier { return }
        let isXcode = app?.bundleIdentifier == Xcode.bundleID
        HotKeys.shared.isEnabled = isXcode
        Log.trace("frontmost: \(app?.bundleIdentifier ?? "none")")
        if isXcode {
            xcode = app
            if isOpen {
                startTracking()
                step()
            }
        } else {
            stopTracking()
            panel.orderOut(nil)
        }
    }

    private func xcodeQuit() {
        documents = [:]
        window = nil
        xcode = nil
        isOpen = false
        stopTracking()
        panel.orderOut(nil)
    }

    private func startTracking() {
        guard timer == nil else { return }
        // 60 Hz while the panel is up, so it moves with the window as you drag or resize it.
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        RunLoop.main.add(timer, forMode: .common)   // keep following during menu and resize tracking
        self.timer = timer
    }

    private func stopTracking() {
        timer?.invalidate()
        timer = nil
    }

    private func step() {
        guard isOpen, let app = xcode, Xcode.isFrontmost(app) else { return }
        let front = WindowList.frontWindow(of: app.processIdentifier)
        if front?.id != window?.id {
            frontWindowChanged(to: front)
        } else if let front, front.frame != window?.frame {
            window = front
            layoutPanel()
        }
    }

    private func frontWindowChanged(to front: XcodeWindow?) {
        Log.trace("front Xcode window: \(front.map { "\($0.id) \($0.frame)" } ?? "none")")
        guard let front else {
            window = nil
            panel.orderOut(nil)
            return
        }
        attach(to: front, focus: false)
    }

    /// Shows the terminals of the project in `front`, after asking Xcode which project that is.
    private func attach(to front: XcodeWindow, focus: Bool, newTab: Bool = false, asked: Bool = false) {
        window = front
        if automationDenied {
            present(directory: FileManager.default.homeDirectoryForCurrentUser, focus: focus, newTab: newTab)
            return
        }
        if let path = documents[front.id] {
            if let directory = Xcode.projectDirectory(forDocumentPath: path) {
                present(directory: directory, focus: focus, newTab: newTab)
            } else {
                // Settings, Organizer, a sheet: no project to show a terminal for.
                panel.orderOut(nil)
            }
            return
        }
        if asked {
            documents[front.id] = ""
            panel.orderOut(nil)
            return
        }
        lookUpDocuments { [weak self] failed in
            guard let self, self.isOpen, let window = self.window, window.id == front.id else { return }
            if failed {
                self.present(directory: FileManager.default.homeDirectoryForCurrentUser, focus: focus, newTab: newTab)
            } else {
                self.attach(to: window, focus: focus, newTab: newTab, asked: true)
            }
        }
    }

    private func lookUpDocuments(then completion: @escaping (Bool) -> Void) {
        afterLookup.append(completion)
        guard !lookupInFlight else { return }
        lookupInFlight = true
        Xcode.documentPaths { [weak self] result in
            guard let self else { return }
            self.lookupInFlight = false
            var failed = false
            switch result {
            case .windows(let windows):
                Log.trace("Xcode windows: \(windows)")
                self.automationDenied = false
                self.documents.merge(windows) { $1 }
            case .notAuthorized:
                Log.trace("Automation access to Xcode denied")
                self.automationDenied = true
            case .failed(let message):
                Log.trace("asking Xcode failed: \(message)")
                failed = true
            }
            self.model.notice = self.automationDenied ? "Allow Automation for the project folder" : nil
            let callbacks = self.afterLookup
            self.afterLookup = []
            callbacks.forEach { $0(failed) }
        }
    }

    // MARK: Tabs

    var selectedTab: TerminalTab? {
        guard let path = currentPath, let project = projects[path] else { return nil }
        return project.tabs.first { $0.id == project.selected } ?? project.tabs.first
    }

    private func present(directory: URL, focus: Bool, newTab: Bool) {
        let path = directory.standardizedFileURL.path
        var project = projects[path] ?? Project()
        if project.tabs.isEmpty || newTab {
            let tab = makeTab(in: directory)
            project.tabs.append(tab)
            project.selected = tab.id
        }
        projects[path] = project
        currentPath = path
        showSelectedTab()
        layoutPanel()
        if !panel.isVisible { panel.orderFrontRegardless() }
        if focus { focusTerminal() }
    }

    private func makeTab(in directory: URL) -> TerminalTab {
        let tab = TerminalTab(directory: directory, theme: theme)
        tab.onTitleChange = { [weak self] in self?.updateModel() }
        tab.onExit = { [weak self] tab in self?.remove(tab) }
        Log.trace("new terminal in \(directory.path)")
        return tab
    }

    private func select(_ id: UUID) {
        guard let path = currentPath, projects[path]?.tabs.contains(where: { $0.id == id }) == true else { return }
        projects[path]?.selected = id
        showSelectedTab()
        focusTerminal()
    }

    private func killTab(_ id: UUID) {
        guard let path = currentPath, let tab = projects[path]?.tabs.first(where: { $0.id == id }) else { return }
        remove(tab)
        tab.hangUp()
    }

    /// Takes a tab out when its shell exits or is killed. Closing the last one hides the panel.
    private func remove(_ tab: TerminalTab) {
        tab.view.removeFromSuperview()
        for (path, var project) in projects {
            guard let index = project.tabs.firstIndex(where: { $0 === tab }) else { continue }
            project.tabs.remove(at: index)
            if project.selected == tab.id, !project.tabs.isEmpty {
                project.selected = project.tabs[min(index, project.tabs.count - 1)].id
            }
            projects[path] = project.tabs.isEmpty ? nil : project
            if path == currentPath {
                if project.tabs.isEmpty {
                    content.setTerminal(nil)
                    close()
                } else {
                    let hadKeyboard = panel.isKeyWindow
                    showSelectedTab()
                    if hadKeyboard { focusTerminal() }
                }
            }
            return
        }
    }

    private func showSelectedTab() {
        content.setTerminal(selectedTab?.view)
        updateModel()
    }

    private func updateModel() {
        guard let path = currentPath, let project = projects[path] else {
            model.tabs = []
            model.project = ""
            return
        }
        // Several tabs that all say "zsh" get numbers, as in VS Code.
        let titles = project.tabs.map(\.title)
        model.tabs = project.tabs.enumerated().map { index, tab in
            let duplicate = titles.filter { $0 == tab.title }.count > 1
            return PanelModel.Tab(id: tab.id, title: duplicate ? "\(tab.title) \(index + 1)" : tab.title)
        }
        model.selected = project.selected
        model.project = (path as NSString).abbreviatingWithTildeInPath
    }

    private func focusTerminal() {
        guard let tab = selectedTab else { return }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(tab.view)
    }

    // MARK: Size and position

    /// Height of a bottom or top panel, or width of a side panel, clamped to leave Xcode usable.
    private func panelSize(for position: PanelPosition, in window: NSRect, maximized: Bool) -> CGFloat {
        if position.isSide {
            let available = window.width - PanelMetrics.reservedWidth - PanelMetrics.inset
            let wanted = maximized ? available : prefs.panelWidth
            return max(PanelMetrics.minimumWidth, min(wanted, available))
        }
        let available = window.height - PanelMetrics.reservedHeight - PanelMetrics.inset
        let wanted = maximized ? available : prefs.panelHeight
        return max(PanelMetrics.minimumHeight, min(wanted, available))
    }

    private func panelFrame(for position: PanelPosition, in window: NSRect, maximized: Bool) -> NSRect {
        let inset = PanelMetrics.inset
        let size = panelSize(for: position, in: window, maximized: maximized)
        let top = window.maxY - PanelMetrics.toolbarHeight   // just below Xcode's toolbar
        let frame: NSRect = switch position {
        case .bottom: NSRect(x: window.minX + inset, y: window.minY + inset, width: window.width - 2 * inset, height: size)
        case .top: NSRect(x: window.minX + inset, y: top - size, width: window.width - 2 * inset, height: size)
        case .left: NSRect(x: window.minX + inset, y: window.minY + inset, width: size, height: top - window.minY - inset)
        case .right: NSRect(x: window.maxX - inset - size, y: window.minY + inset, width: size, height: top - window.minY - inset)
        }
        return frame.integral
    }

    private func layoutPanel(animated: Bool = false) {
        guard let window else { return }
        let frame = panelFrame(for: position, in: window.frame, maximized: model.maximized)
        guard panel.frame != frame else { return }
        if animated && panel.isVisible {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
    }

    private func toggleMaximize() {
        model.maximized.toggle()
        layoutPanel(animated: true)
    }

    private func beginResize() {
        dragStartSize = position.isSide ? panel.frame.width : panel.frame.height
        model.maximized = false
    }

    /// Dragging the edge that faces the editor: towards the editor makes the panel bigger.
    private func resize(by delta: CGPoint) {
        guard let start = dragStartSize, let window else { return }
        let change: CGFloat = switch position {
        case .bottom: delta.y
        case .top: -delta.y
        case .left: delta.x
        case .right: -delta.x
        }
        if position.isSide {
            let available = window.frame.width - PanelMetrics.reservedWidth - PanelMetrics.inset
            prefs.panelWidth = max(PanelMetrics.minimumWidth, min(start + change, available))
        } else {
            let available = window.frame.height - PanelMetrics.reservedHeight - PanelMetrics.inset
            prefs.panelHeight = max(PanelMetrics.minimumHeight, min(start + change, available))
        }
        layoutPanel()
    }

    /// Dragging the tab bar: a preview follows the edge nearest the pointer, and letting go docks
    /// the panel there.
    private func dockDrag(_ phase: DockDrag) {
        guard let window else { return }
        switch phase {
        case .changed:
            let target = Self.nearestEdge(to: NSEvent.mouseLocation, in: window.frame)
            if dockTarget == nil { panel.alphaValue = 0.55 }
            guard target != dockTarget else { return }
            dockTarget = target
            dockPreview.show(at: panelFrame(for: target, in: window.frame, maximized: false), above: panel)
        case .ended:
            panel.alphaValue = 1
            dockPreview.orderOut(nil)
            if let target = dockTarget { move(to: target) }
            dockTarget = nil
        }
    }

    /// The window edge closest to the point, relative to the window's size.
    private static func nearestEdge(to point: NSPoint, in frame: NSRect) -> PanelPosition {
        let distances: [(PanelPosition, CGFloat)] = [
            (.bottom, (point.y - frame.minY) / frame.height),
            (.top, (frame.maxY - point.y) / frame.height),
            (.left, (point.x - frame.minX) / frame.width),
            (.right, (frame.maxX - point.x) / frame.width),
        ]
        return distances.min { $0.1 < $1.1 }!.0
    }

    // MARK: Theme

    private static func loadTheme() -> TerminalTheme {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return XcodeTheme.load(dark: dark)
    }

    private func reloadTheme() {
        let latest = Self.loadTheme()
        guard latest != theme else { return }
        theme = latest
        content.setBackground(theme.background)
        for project in projects.values { project.tabs.forEach { $0.apply(theme) } }
    }
}
