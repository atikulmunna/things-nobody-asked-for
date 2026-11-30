import AppKit
import Combine
import MacToysKit
import SwiftUI

/// Always on Top (was GlassPin): keeps a window above all others, with a styled border, like
/// PowerToys' Always on Top.
@MainActor
public final class PinTool: Tool {
    public let id = "pin"
    public let name = "Always on Top"
    public let summary = "Keep any window in front of all the others, with a coloured border around it. Like PowerToys’ Always on Top."
    public var shortcut: String? { prefs.hotKey.displayString }
    public private(set) var isRunning = false
    public var openSettings: (() -> Void)?

    private let prefs = Prefs.shared
    private var manager: PinManager?
    private var subscriptions: Set<AnyCancellable> = []

    public init() {}

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        Demo.applyAppearance()
        let manager = PinManager(prefs: prefs)
        self.manager = manager
        HotKeyCenter.shared.onPress = { [weak self] in self?.togglePin() }
        prefs.$hotKey.sink { HotKeyCenter.shared.set($0) }.store(in: &subscriptions)
        for id in Demo.windowsToPin { manager.pin(id) }
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        subscriptions.removeAll()
        HotKeyCenter.shared.set(nil)
        HotKeyCenter.shared.onPress = nil
        manager?.unpinAll(sound: false)
        manager = nil
    }

    public func prepareForQuit() {
        manager?.unpinAll(sound: false)
    }

    private func togglePin() {
        guard Permissions.accessibility else {
            Permissions.requestAccessibility()
            openSettings?()
            return
        }
        manager?.toggleFocusedWindow()
    }

    // MARK: Menu bar

    public func populateMenu(_ menu: NSMenu) {
        guard let manager else { return }
        manager.refreshTitles()

        let toggle = item("Pin or Unpin Active Window", #selector(togglePinFromMenu))
        let combo = prefs.hotKey
        if let key = Keyboard.character(for: Int(combo.keyCode)) {
            toggle.keyEquivalent = key.lowercased()
            toggle.keyEquivalentModifierMask = combo.eventModifierFlags
        }
        menu.addItem(toggle)

        if !manager.pins.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: "Pinned — click to unpin"))
            for pin in manager.pins {
                let entry = item(pin.displayName, #selector(unpinFromMenu(_:)))
                entry.representedObject = pin
                entry.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)
                entry.toolTip = "Unpin this window"
                menu.addItem(entry)
            }
            menu.addItem(item("Unpin All", #selector(unpinAll)))
        }
    }

    /// Whether any window is pinned, for the menu bar icon.
    public var hasPins: Bool { !(manager?.pins.isEmpty ?? true) }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    /// The menu bar doesn't take the front from your app, so "the window you're using" is still it.
    @objc private func togglePinFromMenu() { togglePin() }

    @objc private func unpinFromMenu(_ sender: NSMenuItem) {
        if let pin = sender.representedObject as? PinnedWindow { manager?.unpin(pin) }
    }

    @objc private func unpinAll() { manager?.unpinAll() }

    // MARK: Settings

    public func makeSettingsView() -> AnyView {
        guard let manager else { return AnyView(ToolOffView(name: name)) }
        return AnyView(SettingsView(prefs: prefs, manager: manager))
    }
}
