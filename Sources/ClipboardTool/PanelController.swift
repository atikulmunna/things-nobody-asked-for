import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

/// What the panel's views can ask for.
struct PanelActions {
    var paste: (ClipItem, _ plainText: Bool) -> Void = { _, _ in }
    var copy: (ClipItem) -> Void = { _ in }
    var togglePin: (ClipItem) -> Void = { _ in }
    var delete: (ClipItem) -> Void = { _ in }
    var clearAll: () -> Void = {}
    var insertEmoji: (_ text: String, _ keepOpen: Bool) -> Void = { _, _ in }
    var openSettings: () -> Void = {}
    var requestAccess: () -> Void = {}
}

enum PanelTab: CaseIterable {
    case clipboard, emoji

    var title: String { self == .clipboard ? "Clipboard" : "Emoji" }
    var symbol: String { self == .clipboard ? "list.clipboard" : "face.smiling" }
}

/// Search, tabs and keyboard selection for the panel.
@MainActor
final class PanelModel: ObservableObject {
    @Published var tab: PanelTab = .clipboard {
        didSet {
            guard tab != oldValue else { return }
            query = ""
            emojiHover.cell = nil
            refreshEmoji(resetSelection: true)
        }
    }
    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            if tab == .clipboard {
                selectedID = visibleItems.first?.id
            } else {
                refreshEmoji(resetSelection: true)
            }
        }
    }
    @Published var pinnedOnly = false {
        didSet { if pinnedOnly != oldValue { selectedID = visibleItems.first?.id } }
    }
    @Published var selectedID: ClipItem.ID?
    @Published var accessibilityTrusted = true
    /// Bumped each time the panel opens, so the view can reset focus and scroll position.
    @Published private(set) var openCount = 0

    // Emoji tab
    @Published private(set) var emojiSections: [EmojiSection] = []
    @Published var emojiSelection: EmojiCell.ID?
    /// Kept apart so hovering redraws only the footer, not the whole grid.
    let emojiHover = EmojiHover()
    static let emojiColumns = 8
    private var emojiRows: [[EmojiCell]] = []
    private var emojiPositions: [EmojiCell.ID: (row: Int, column: Int)] = [:]

    var actions = PanelActions()
    let store: ClipStore
    let catalog: EmojiCatalog
    private var subscriptions: Set<AnyCancellable> = []

    init(store: ClipStore, catalog: EmojiCatalog) {
        self.store = store
        self.catalog = catalog
        // Rebuild the grid when the list loads, a tone is picked or recents change.
        catalog.objectWillChange
            .sink { [weak self] _ in DispatchQueue.main.async { self?.refreshEmoji(resetSelection: false) } }
            .store(in: &subscriptions)
    }

    // MARK: Clipboard

    var visibleItems: [ClipItem] {
        let query = query.trimmingCharacters(in: .whitespaces)
        return store.items.filter { item in
            (!pinnedOnly || item.pinned) && (query.isEmpty || item.matches(query))
        }
    }

    var selectedItem: ClipItem? {
        let items = visibleItems
        return items.first { $0.id == selectedID } ?? items.first
    }

    func prepareForOpen(tab: PanelTab, accessibilityTrusted: Bool) {
        self.tab = tab
        query = ""
        pinnedOnly = false
        emojiHover.cell = nil
        self.accessibilityTrusted = accessibilityTrusted
        selectedID = store.items.first?.id
        refreshEmoji(resetSelection: true)
        openCount += 1
    }

    func moveSelection(by delta: Int) {
        let items = visibleItems
        guard !items.isEmpty else { return }
        let current = items.firstIndex { $0.id == selectedItem?.id } ?? 0
        selectedID = items[min(max(current + delta, 0), items.count - 1)].id
    }

    /// Keeps the selection on the same row after the selected entry is deleted.
    func selectNeighbor(at index: Int) {
        let items = visibleItems
        guard !items.isEmpty else { selectedID = nil; return }
        selectedID = items[min(index, items.count - 1)].id
    }

    // MARK: Emoji

    var selectedEmoji: EmojiCell? {
        guard let emojiSelection, let position = emojiPositions[emojiSelection] else { return emojiRows.first?.first }
        return emojiRows[position.row][position.column]
    }

    func refreshEmoji(resetSelection: Bool) {
        let tone = catalog.skinTone
        var sections: [EmojiSection] = []
        let query = query.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            let results = catalog.search(query)
            sections.append(EmojiSection(id: "results", title: "Results", symbol: "magnifyingglass", cells: results.map {
                EmojiCell(id: "results/\($0.e)", text: $0.withTone(tone), name: $0.n)
            }))
        } else {
            if !catalog.recents.isEmpty {
                sections.append(EmojiSection(id: "recent", title: "Recently Used", symbol: "clock", cells: catalog.recents.map {
                    EmojiCell(id: "recent/\($0)", text: $0, name: catalog.emoji(for: $0)?.n ?? "")
                }))
            }
            for group in catalog.groups {
                sections.append(EmojiSection(id: group.id, title: group.title, symbol: group.symbol, cells: group.items.map {
                    EmojiCell(id: "\(group.id)/\($0.e)", text: $0.withTone(tone), name: $0.n)
                }))
            }
        }
        emojiSections = sections

        // Rows as laid out in the grid, for moving up and down across sections.
        emojiRows = sections.flatMap { section in
            stride(from: 0, to: section.cells.count, by: Self.emojiColumns).map {
                Array(section.cells[$0..<min($0 + Self.emojiColumns, section.cells.count)])
            }
        }
        emojiPositions = [:]
        for (row, cells) in emojiRows.enumerated() {
            for (column, cell) in cells.enumerated() { emojiPositions[cell.id] = (row, column) }
        }
        if resetSelection || emojiSelection.map({ emojiPositions[$0] == nil }) ?? true {
            emojiSelection = emojiRows.first?.first?.id
        }
    }

    func moveEmojiSelection(dx: Int, dy: Int) {
        guard !emojiRows.isEmpty else { return }
        var (row, column) = emojiSelection.flatMap { emojiPositions[$0] } ?? (0, 0)
        if dx != 0 {
            // Left and right run on through the rows.
            let flat = emojiRows.flatMap { $0 }
            let index = flat.firstIndex { $0.id == emojiRows[row][column].id } ?? 0
            emojiSelection = flat[min(max(index + dx, 0), flat.count - 1)].id
            return
        }
        row = min(max(row + dy, 0), emojiRows.count - 1)
        column = min(column, emojiRows[row].count - 1)
        emojiSelection = emojiRows[row][column].id
    }
}

/// The floating panel: opens near the text cursor, takes the keyboard without activating
/// GlassClip (so the app you were typing in keeps focus), and pastes back into it.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    static let size = CGSize(width: 384, height: 540)

    var onOpenSettings: (() -> Void)?

    private let panel = ClipPanel(size: PanelController.size)
    private let model: PanelModel
    private let store: ClipStore
    private let catalog: EmojiCatalog
    private let prefs: Prefs
    private let watcher: PasteboardWatcher
    private var keyMonitor: Any?
    /// The app that was in front when the panel opened, which receives the paste.
    private var targetApp: NSRunningApplication?
    /// Where GlassClip last put the panel, to tell your drags apart from its own placement.
    private var placedOrigin = NSPoint.zero

    init(store: ClipStore, catalog: EmojiCatalog, prefs: Prefs, watcher: PasteboardWatcher) {
        self.store = store
        self.catalog = catalog
        self.prefs = prefs
        self.watcher = watcher
        self.model = PanelModel(store: store, catalog: catalog)
        super.init()

        model.actions = PanelActions(
            paste: { [weak self] item, plain in self?.paste(item, plainText: plain) },
            copy: { [weak self] item in self?.copy(item) },
            togglePin: { [weak self] item in self?.store.togglePin(item) },
            delete: { [weak self] item in self?.delete(item) },
            clearAll: { [weak self] in self?.store.clearUnpinned() },
            insertEmoji: { [weak self] text, keepOpen in self?.insertEmoji(text, keepOpen: keepOpen) },
            openSettings: { [weak self] in self?.openSettings() },
            requestAccess: { [weak self] in
                self?.hide()
                Accessibility.requestTrust()
                Accessibility.openSettings()
            })

        let host = ClipHostingView(rootView: PanelView(model: model, store: store, catalog: catalog))
        host.frame = NSRect(origin: .zero, size: Self.size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.delegate = self
    }

    var isVisible: Bool { panel.isVisible }

    /// The shortcut for a tab: opens the panel on it, switches to it, or closes the panel if it's showing.
    func toggle(_ tab: PanelTab) {
        if panel.isVisible {
            if model.tab == tab { hide() } else { model.tab = tab }
        } else {
            show(tab)
        }
    }

    func show(_ tab: PanelTab = .clipboard) {
        let front = NSWorkspace.shared.frontmostApplication
        targetApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        model.prepareForOpen(tab: tab, accessibilityTrusted: Accessibility.isTrusted)
        if let query = Demo.query { model.query = query }
        placedOrigin = origin(for: Self.size)
        panel.setFrameOrigin(placedOrigin)
        present()
    }

    func hide() {
        removeKeyMonitor()
        guard panel.isVisible else { return }
        panel.orderOut(nil)
    }

    /// Remembers where you drag the panel (for "Where you last moved it").
    func windowDidMove(_ notification: Notification) {
        let origin = panel.frame.origin
        guard panel.isVisible, origin != placedOrigin else { return }
        placedOrigin = origin
        prefs.defaults.set(NSStringFromPoint(origin), forKey: "panelOrigin")
    }

    func windowDidResignKey(_ notification: Notification) {
        // Clicking anywhere else closes the panel (the demo keeps it up for screenshots).
        if Demo.opensPanel == nil { hide() }
    }

    private func present() {
        panel.alphaValue = 0
        if Demo.opensPanel != nil {
            // Screenshot runs must not take the keyboard from whatever you're typing in.
            panel.orderFrontRegardless()
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            panel.animator().alphaValue = 1
        }
        installKeyMonitor()
    }

    // MARK: Actions

    private func paste(_ item: ClipItem, plainText: Bool) {
        store.writeToPasteboard(item, plainText: plainText)
        watcher.skipCurrentChange()
        store.promote(item)
        let target = targetApp
        hide()
        // Without Accessibility access the entry is on the clipboard and ⌘V is up to the user.
        guard prefs.autoPaste, let target, Accessibility.isTrusted else { return }
        if !target.isActive { target.activate() }
        // Give the app's window a moment to take keyboard focus back from the panel.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) {
            Accessibility.pressPaste()
        }
    }

    /// Types the emoji where the cursor is, leaving the clipboard alone. With `keepOpen` the panel
    /// comes back afterwards, to pick several in a row.
    private func insertEmoji(_ text: String, keepOpen: Bool) {
        catalog.noteUsed(text)
        let target = targetApp
        hide()
        guard prefs.autoPaste, let target, Accessibility.isTrusted else {
            // Without Accessibility access, copy it for ⌘V (and keep it out of the history).
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            watcher.skipCurrentChange()
            return
        }
        if !target.isActive { target.activate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) {
            Accessibility.type(text)
            guard keepOpen else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { self.present() }
        }
    }

    private func copy(_ item: ClipItem) {
        store.writeToPasteboard(item, plainText: false)
        watcher.skipCurrentChange()
        store.promote(item)
        hide()
    }

    private func delete(_ item: ClipItem) {
        let index = model.visibleItems.firstIndex { $0.id == item.id } ?? 0
        let wasSelected = model.selectedItem?.id == item.id
        store.delete(item)
        if wasSelected { model.selectNeighbor(at: index) }
    }

    private func openSettings() {
        hide()
        onOpenSettings?()
    }

    // MARK: Keyboard

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return self.handleKey(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// Navigation keys are handled here; everything else goes on to the search field.
    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let keyCode = Int(event.keyCode)

        switch keyCode {
        case kVK_Escape:
            if !model.query.isEmpty { model.query = "" } else { hide() }
            return true
        case kVK_Tab:
            model.tab = model.tab == .clipboard ? .emoji : .clipboard
            return true
        default:
            break
        }
        if flags == .command, event.charactersIgnoringModifiers == "," {
            openSettings()
            return true
        }
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
            hide()
            return true
        }
        return model.tab == .emoji ? handleEmojiKey(keyCode, flags: flags) : handleClipboardKey(event, keyCode, flags: flags)
    }

    private func handleEmojiKey(_ keyCode: Int, flags: NSEvent.ModifierFlags) -> Bool {
        switch keyCode {
        case kVK_LeftArrow: model.moveEmojiSelection(dx: -1, dy: 0)
        case kVK_RightArrow: model.moveEmojiSelection(dx: 1, dy: 0)
        case kVK_UpArrow: model.moveEmojiSelection(dx: 0, dy: -1)
        case kVK_DownArrow: model.moveEmojiSelection(dx: 0, dy: 1)
        case kVK_PageUp: model.moveEmojiSelection(dx: 0, dy: -5)
        case kVK_PageDown: model.moveEmojiSelection(dx: 0, dy: 5)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if let cell = model.selectedEmoji { insertEmoji(cell.text, keepOpen: flags.contains(.shift)) }
        default:
            return false
        }
        return true
    }

    private func handleClipboardKey(_ event: NSEvent, _ keyCode: Int, flags: NSEvent.ModifierFlags) -> Bool {
        switch keyCode {
        case kVK_DownArrow:
            model.moveSelection(by: 1)
            return true
        case kVK_UpArrow:
            model.moveSelection(by: -1)
            return true
        case kVK_PageDown:
            model.moveSelection(by: 5)
            return true
        case kVK_PageUp:
            model.moveSelection(by: -5)
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if let item = model.selectedItem { paste(item, plainText: flags.contains(.shift)) }
            return true
        default:
            break
        }

        guard flags == .command else { return false }
        if keyCode == kVK_Delete || keyCode == kVK_ForwardDelete {
            if let item = model.selectedItem { delete(item) }
            return true
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "p":
            if let item = model.selectedItem { store.togglePin(item) }
            return true
        case let digits? where Int(digits).map((1...9).contains) == true:
            let items = model.visibleItems
            let index = Int(digits)! - 1
            if index < items.count { paste(items[index], plainText: false) }
            return true
        default:
            return false
        }
    }

    // MARK: Placement

    private func origin(for size: CGSize) -> NSPoint {
        let anchor: CGRect
        switch prefs.position {
        case .caret: anchor = Accessibility.caretRect() ?? mouseAnchor()
        case .mouse: anchor = mouseAnchor()
        case .center: return centeredOrigin(for: size)
        case .remembered:
            if let saved = rememberedOrigin(for: size) { return saved }
            anchor = Accessibility.caretRect() ?? mouseAnchor()
        }

        let center = CGPoint(x: anchor.midX, y: anchor.midY)
        let screen = NSScreen.screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(center) }
            ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        let gap: CGFloat = 8

        // Below the cursor, lined up with it; above it when there is no room below.
        var x = anchor.minX - 18
        var y = anchor.minY - gap - size.height
        if y < visible.minY + gap { y = anchor.maxY + gap }
        x = min(max(x, visible.minX + gap), visible.maxX - size.width - gap)
        y = min(max(y, visible.minY + gap), visible.maxY - size.height - gap)
        return NSPoint(x: x, y: y)
    }

    /// The last dragged-to spot, if it is still on a screen (displays can change).
    private func rememberedOrigin(for size: CGSize) -> NSPoint? {
        guard let string = prefs.defaults.string(forKey: "panelOrigin") else { return nil }
        let frame = NSRect(origin: NSPointFromString(string), size: size)
        guard let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(frame) }) else { return nil }
        let visible = screen.visibleFrame
        return NSPoint(x: min(max(frame.minX, visible.minX), visible.maxX - size.width),
                       y: min(max(frame.minY, visible.minY), visible.maxY - size.height))
    }

    private func mouseAnchor() -> CGRect {
        let point = NSEvent.mouseLocation
        return CGRect(x: point.x, y: point.y, width: 0, height: 0)
    }

    private func centeredOrigin(for size: CGSize) -> NSPoint {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        return NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2 + visible.height * 0.08)
    }
}

/// A borderless, transparent panel that can take the keyboard without activating the app.
final class ClipPanel: NSPanel {
    init(size: CGSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        isMovable = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        becomesKeyOnlyIfNeeded = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Lets a click land on an entry even if the panel had lost key status.
final class ClipHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
