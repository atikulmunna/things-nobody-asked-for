import AppKit
import Combine
import MacToysKit
import SwiftUI

/// Clipboard History (was GlassClip): Win+V-style clipboard history, emoji, and screenshots copied
/// to the clipboard.
@MainActor
public final class ClipboardTool: Tool {
    public let id = "clipboard"
    public let name = "Clipboard History"
    public let summary = "Everything you copy, a shortcut away, plus emoji and screenshots ready to paste. Like Windows' Win+V."
    public var shortcut: String? { "\(prefs.hotKey.displayString)  ·  Emoji \(prefs.emojiHotKey.displayString)" }
    public private(set) var isRunning = false
    public var openSettings: (() -> Void)?

    private let prefs = Prefs.shared
    private let watcher = PasteboardWatcher()
    private let screenshots = ScreenshotWatcher()
    private let catalog = EmojiCatalog.shared
    private var store: ClipStore?
    private var panel: PanelController?
    private var subscriptions: Set<AnyCancellable> = []

    public init() {}

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        Demo.applyAppearance()

        let directory = Demo.isOn ? Demo.prepareDirectory()
            : (Demo.dataDirectory ?? ToolFiles.directory("Clipboard History", importingFrom: "GlassClip"))
        let store = ClipStore(directory: directory, prefs: prefs)
        store.load()
        self.store = store
        catalog.load()
        let panel = PanelController(store: store, catalog: catalog, prefs: prefs, watcher: watcher)
        panel.onOpenSettings = { [weak self] in self?.openSettings?() }
        self.panel = panel

        if Demo.isOn {
            // The demo shows sample history only: it never reads your clipboard, screenshots or shortcuts.
            Demo.seed(store, catalog: catalog)
        } else {
            watcher.isPaused = { [prefs] in prefs.paused }
            watcher.onCapture = { [weak store] capture in store?.add(capture) }
            watcher.start()

            screenshots.onScreenshot = { [weak self] png, _ in self?.copyScreenshot(png) }
            prefs.$copyScreenshots.sink { [weak self] enabled in
                if enabled { self?.screenshots.start() } else { self?.screenshots.stop() }
            }.store(in: &subscriptions)

            HotKeyCenter.shared.onPress = { [weak self] action in
                self?.panel?.toggle(action == .emoji ? .emoji : .clipboard)
            }
            prefs.$hotKey.sink { HotKeyCenter.shared.set($0, for: .clipboard) }.store(in: &subscriptions)
            prefs.$emojiHotKey.sink { HotKeyCenter.shared.set($0, for: .emoji) }.store(in: &subscriptions)
        }

        prefs.$historyLimit.dropFirst().sink { [weak store] limit in
            store?.trim(limit: limit)
        }.store(in: &subscriptions)
        // @Published fires before the value is stored, so save on the next turn.
        prefs.$persistHistory.dropFirst().sink { [weak store] _ in
            DispatchQueue.main.async { store?.saveNow() }
        }.store(in: &subscriptions)

        if let tab = Demo.opensPanel {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.panel?.show(tab) }
        }
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        subscriptions.removeAll()
        watcher.stop()
        screenshots.stop()
        HotKeyCenter.shared.set(nil, for: .clipboard)
        HotKeyCenter.shared.set(nil, for: .emoji)
        HotKeyCenter.shared.onPress = nil
        panel?.hide()
        panel = nil
        store?.prepareForQuit()
        store = nil
    }

    public func prepareForQuit() {
        store?.prepareForQuit()
    }

    /// A new screenshot goes on the clipboard, ready to paste, and into the history.
    private func copyScreenshot(_ png: Data) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([PasteboardImage.item(png: png)])
        watcher.skipCurrentChange()
        guard !prefs.paused else { return }
        store?.add(Capture(kind: .image, blobs: [Capture.Blob(type: NSPasteboard.PasteboardType.png.rawValue, data: png)],
                           sourceBundleID: "com.apple.screenshot.launcher", sourceAppName: "Screenshot"))
    }

    // MARK: Menu bar

    public func populateMenu(_ menu: NSMenu) {
        let open = item("Open Clipboard History", #selector(openPanel))
        let combo = prefs.hotKey
        if let key = Keyboard.character(for: Int(combo.keyCode)) {
            open.keyEquivalent = key.lowercased()
            open.keyEquivalentModifierMask = combo.eventModifierFlags
        }
        menu.addItem(open)

        let emoji = item("Open Emoji", #selector(openEmoji))
        let emojiCombo = prefs.emojiHotKey
        if let key = Keyboard.character(for: Int(emojiCombo.keyCode)) {
            emoji.keyEquivalent = key.lowercased()
            emoji.keyEquivalentModifierMask = emojiCombo.eventModifierFlags
        }
        menu.addItem(emoji)

        let pause = item("Pause Recording", #selector(togglePause))
        pause.state = prefs.paused ? .on : .off
        menu.addItem(pause)
        menu.addItem(item("Clear History", #selector(clearHistory)))
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func openPanel() {
        // Let the menu finish closing first, so the panel can take the keyboard.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.panel?.show(.clipboard) }
    }

    @objc private func openEmoji() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.panel?.show(.emoji) }
    }

    @objc private func togglePause() { prefs.paused.toggle() }
    @objc private func clearHistory() { store?.clearUnpinned() }

    // MARK: Settings

    public func makeSettingsView() -> AnyView {
        guard let store else {
            return AnyView(ToolOffView(name: name))
        }
        return AnyView(SettingsView(prefs: prefs, store: store, screenshots: screenshots))
    }
}
