import AppKit
import JunkDroidCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var window: NSWindow?
    private let model = AppModel()
    private let updater = Updater(running: .init(.main))

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Demo.isOn { Demo.prepare() }
        // True black, always: the whole look is built for it.
        NSApp.appearance = NSAppearance(named: .darkAqua)
        if let page = ProcessInfo.processInfo.environment["JUNKDROID_PAGE"].flatMap(AppModel.Page.init(rawValue:)) { model.page = page }
        NSApp.setActivationPolicy(.regular)
        NSApp.mainMenu = makeMenu()

        let content = NSHostingView(rootView: RootView(model: model, updater: updater))
        content.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "JunkDroid"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .black
        window.contentView = content
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 560, height: 480)
        window.center()
        if !Demo.isOn {
            window.setFrameUsingName("JunkDroid")
            window.setFrameAutosaveName("JunkDroid")
        }
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        model.rescan()
        if Demo.isOn { Task { await Demo.autoplay(model, updater) } }
        startUpdater()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        if Demo.isOn { try? FileManager.default.removeItem(at: Demo.root) }
    }

    /// Quitting mid-clean would leave the job half done with no way to undo it.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Docker finishes, or stops cleanly, by itself.
        (model.phase == .cleaning && model.page != .docker) || model.phase == .undoing ? .terminateCancel : .terminateNow
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.refreshUsers()
        Task { await model.refreshDocker() }
    }

    @objc private func rescan() { model.rescan() }

    // MARK: Updates

    /// JUNKDROID_UPDATE=1 installs a new version without asking, if there is one. Scripts/test-update.sh uses it.
    private let updatesAtOnce = ProcessInfo.processInfo.environment["JUNKDROID_UPDATE"] != nil
    private var canUpdate: Bool { updater.isAble && (!Demo.isOn || updatesAtOnce) }

    private func startUpdater() {
        updater.isBusy = { [model] in model.isOccupied }
        updater.show = { NSWorkspace.shared.open($0) }
        updater.quit = {
            // An open question would keep JunkDroid from quitting.
            for window in NSApp.windows { if let sheet = window.attachedSheet { window.endSheet(sheet) } }
            NSApp.terminate(nil)
        }
        updater.arrive()
        guard canUpdate else { return }
        Task { [updater, updatesAtOnce] in
            guard updatesAtOnce else { return await updater.keepLooking() }
            await updater.check()
            updater.asks = false
            await updater.install()
        }
    }

    @objc private func checkForUpdates() {
        window?.makeKeyAndOrderFront(nil)
        Task { await updater.ask() }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(checkForUpdates) else { return true }
        item.title = updater.found.map { "Update to JunkDroid \($0.version)…" } ?? "Check for Updates…"
        return canUpdate && updater.state == .idle && !model.isOccupied
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let submenu = NSMenu(title: title)
            items.forEach(submenu.addItem)
            let item = NSMenuItem()
            item.submenu = submenu
            menu.addItem(item)
        }
        let scan = NSMenuItem(title: "Scan Again", action: #selector(rescan), keyEquivalent: "r")
        scan.target = self
        let update = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        update.target = self
        add("JunkDroid", [
            NSMenuItem(title: "About JunkDroid", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""),
            update,
            .separator(),
            NSMenuItem(title: "Hide JunkDroid", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"),
            NSMenuItem(title: "Quit JunkDroid", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
        ])
        add("Scan", [scan])
        add("Window", [
            NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"),
            NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
        ])
        return menu
    }
}
