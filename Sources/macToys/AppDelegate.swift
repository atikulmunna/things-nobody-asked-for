import AppKit
import MacToysKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    private let model = AppModel()
    private var settings: SettingsWindowController!
    private var statusItem: NSStatusItem!
    private var terminationSignal: DispatchSourceSignal?
    private let notifier = UpdateNotifier()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // One copy at a time: two would fight over the shortcuts and the notch.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id)
               .contains(where: { $0 != NSRunningApplication.current }) {
            NSApp.terminate(nil)
            return
        }
        // `kill`/`pkill` (as `build.sh install` does) would skip applicationWillTerminate and leave
        // Glass Notch's now-playing helper running; quit normally instead.
        signal(SIGTERM, SIG_IGN)
        let terminationSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        terminationSignal.setEventHandler { NSApp.terminate(nil) }
        terminationSignal.resume()
        self.terminationSignal = terminationSignal

        Launch.applyAppearance()
        NSApp.mainMenu = makeMainMenu()
        settings = SettingsWindowController(model: model)
        for tool in model.tools {
            tool.openSettings = { [weak self, id = tool.id] in self?.settings.show(page: .tool(id)) }
        }
        setUpStatusItem()
        model.startTools()
        setUpUpdates()

        if let page = Launch.settingsPage {
            settings.show(page: page == "general" ? .general : .tool(page))
            if Launch.screenshotMode {
                // Screenshots should show the window active (blue switches, coloured window
                // buttons). macOS won't hand the front to an app launched from a script, so insist.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.activate(ignoringOtherApps: true) }
            }
            if let point = Launch.clickPoint {
                // A real click on the Settings window, at a point measured from its top left.
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.settings.click(at: point) }
            }
            if let target = Launch.navigateTo {
                // As the arrow buttons on the General page do.
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [model] in model.page = .tool(target) }
            }
        } else if !model.hasLaunchedBefore && !Launch.isTest {
            // Like PowerToys: on at login from the start (Settings › General turns it off). Test runs
            // (which often use a copy with its own bundle ID) never register a login item.
            model.setLaunchesAtLogin(true)
            settings.show(page: .general)
        }
        if !Launch.isTest { model.hasLaunchedBefore = true }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings.show(page: nil)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        for tool in model.tools where tool.isRunning { tool.prepareForQuit() }
    }

    // MARK: Updates

    private func setUpUpdates() {
        let updater = model.updater
        // Reopened after an update that macOS didn't let through: say so where the update was started.
        if updater.finishPendingInstall() { settings.show(page: .general) }
        // Test runs don't check, except against a test feed (MACTOYS_UPDATE_FEED).
        guard !Launch.isTest || Updater.testFeed != nil else { return }
        if Updater.testFeed == nil {
            // Notification Center is only touched once there has been an update to announce.
            if UserDefaults.standard.bool(forKey: "updateNotifications") { setUpNotifier() }
            updater.onFoundAutomatically = { [weak self] release in
                UserDefaults.standard.set(true, forKey: "updateNotifications")
                self?.setUpNotifier()
                self?.notifier.post(release)
            }
        }
        updater.startAutomaticChecks()
    }

    private func setUpNotifier() {
        guard notifier.onOpen == nil else { return }
        notifier.onInstall = { [weak self] in self?.installUpdate() }
        notifier.onOpen = { [weak self] in self?.settings.show(page: .general) }
        notifier.setUp()
    }

    /// Installs with Settings › General open, which shows the progress (and any problem).
    private func installUpdate() {
        settings.show(page: .general)
        Task { await model.updater.install() }
    }

    @objc private func checkForUpdates() {
        UpdatePrompt.checkNow(model.updater) { [weak self] in self?.installUpdate() }
    }

    // MARK: Menu bar

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "macToys")
        image?.isTemplate = true
        statusItem.button?.image = image
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu == statusItem.menu else { return }
        menu.removeAllItems()
        if let release = model.updater.available {
            let update = NSMenuItem(title: "Update to macToys \(release.version)…", action: #selector(checkForUpdates), keyEquivalent: "")
            update.target = self
            update.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
            menu.addItem(update)
            menu.addItem(.separator())
        }
        let running = model.tools.filter(\.isRunning)
        for tool in running {
            let item = NSMenuItem(title: tool.name, action: nil, keyEquivalent: "")
            let icon = model.icon(for: tool.id).copy() as! NSImage
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            let submenu = NSMenu(title: tool.name)
            tool.populateMenu(submenu)
            submenu.addItem(.separator())
            let settingsItem = NSMenuItem(title: "\(tool.name) Settings…", action: #selector(openToolSettings(_:)), keyEquivalent: "")
            settingsItem.target = self
            settingsItem.representedObject = tool.id
            submenu.addItem(settingsItem)
            item.submenu = submenu
            menu.addItem(item)
        }
        if running.isEmpty {
            let none = NSMenuItem(title: "All tools are off", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        menu.addItem(.separator())
        let checkItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        checkItem.target = self
        menu.addItem(checkItem)
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(NSMenuItem(title: "Quit macToys", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func openSettings() { settings.show(page: nil) }

    @objc private func openToolSettings(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        settings.show(page: .tool(id))
    }

    // MARK: Main menu

    /// macToys has no visible menu bar, but its windows need these keys: ⌘C, ⌘V, ⌘A and undo in text
    /// fields and the terminal, ⌘W to close, and ⌘T, ⌘W, ⌘K for Xcode Terminal's tabs.
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About macToys", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        let settingsItem = appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(.separator())
        let close = appMenu.addItem(withTitle: "Close", action: #selector(closeWindowOrTab(_:)), keyEquivalent: "w")
        close.target = self
        appMenu.addItem(withTitle: "Quit macToys", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let terminalItem = NSMenuItem()
        let terminal = NSMenu(title: "Terminal")
        let new = terminal.addItem(withTitle: "New Terminal", action: #selector(newTerminalTab), keyEquivalent: "t")
        new.target = self
        let clear = terminal.addItem(withTitle: "Clear", action: #selector(clearTerminal), keyEquivalent: "k")
        clear.target = self
        terminalItem.submenu = terminal
        main.addItem(terminalItem)
        return main
    }

    private var terminalHasKeyboard: Bool { model.terminal.isRunning && model.terminal.hasKeyboard }

    /// ⌘W closes the terminal's tab while it has the keyboard, and the front window otherwise.
    @objc private func closeWindowOrTab(_ sender: Any?) {
        if terminalHasKeyboard {
            model.terminal.killSelectedTab()
        } else {
            NSApp.keyWindow?.performClose(sender)
        }
    }

    @objc private func newTerminalTab() { model.terminal.newTerminalInPanel() }
    @objc private func clearTerminal() { model.terminal.clearTerminal() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(newTerminalTab), #selector(clearTerminal): terminalHasKeyboard
        case #selector(closeWindowOrTab(_:)): terminalHasKeyboard || NSApp.keyWindow != nil
        case #selector(checkForUpdates): !model.updater.isBusy
        default: true
        }
    }
}
