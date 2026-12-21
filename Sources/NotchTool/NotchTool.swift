import AppKit
import Combine
import MacToysKit
import ServiceManagement
import SwiftUI

/// Glass Notch (was GlassNotch): a Liquid Glass notch with now playing, calls, clipboard, Claude
/// Code activity and screenshots, plus a stats widget on the desktop.
@MainActor
public final class NotchTool: Tool {
    public let id = "notch"
    public let name = "Glass Notch"
    public let summary = "A Liquid Glass notch with now playing, calls, clipboard, Claude Code activity and screenshots, and a stats widget on the desktop."
    public let shortcut: String? = nil
    public private(set) var isRunning = false
    public var openSettings: (() -> Void)?

    private var controller: NotchController?
    private var widget: DesktopWidgetController?
    private let iconGuard = DesktopIconGuard()
    private var bag = Set<AnyCancellable>()
    private let welcome = WelcomeWindowController()
    private let prefs = Prefs.shared

    public init() {}

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        BackgroundCursor.enable()
        let controller = NotchController()
        controller.start()
        self.controller = controller
        let widget = DesktopWidgetController()
        iconGuard.widgetFrame = { [weak widget] in widget?.contentFrame }
        widget.onPlaced = { [weak self] in self?.iconGuard.scheduleCheck() }
        widget.start()
        self.widget = widget
        prefs.$showStatsWidget.combineLatest(prefs.$keepIconsClear)
            .map { $0 && $1 }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] on in on ? self?.iconGuard.start() : self?.iconGuard.stop() }
            .store(in: &bag)
        welcome.onFinish = { [weak controller] in controller?.showHello() }
        if !WelcomeWindowController.hasBeenShown { welcome.show() }
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        bag.removeAll()
        iconGuard.stop()
        controller?.shutDown()
        controller = nil
        widget?.shutDown()
        widget = nil
    }

    public func prepareForQuit() {
        // Stops the now-playing helper process too.
        controller?.stop()
        widget?.stop()
    }

    // MARK: Menu bar

    public func populateMenu(_ menu: NSMenu) {
        let glassItem = NSMenuItem(title: "Glass", action: nil, keyEquivalent: "")
        let glassMenu = NSMenu()
        for style in GlassStyle.allCases where GlassSupport.liquidGlass {
            let item = NSMenuItem(title: style.title, action: #selector(selectGlassStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = style.rawValue
            item.state = prefs.glassStyle == style ? .on : .off
            glassMenu.addItem(item)
        }
        let frostLevels: [(String, Double)] = GlassSupport.liquidGlass ? [("None", 0), ("Light", 0.7), ("Medium", 0.88), ("Full", 1.0)] : []
        if !frostLevels.isEmpty {
            glassMenu.addItem(.separator())
            let frostTitle = NSMenuItem(title: "Frost (Waterdrop)", action: nil, keyEquivalent: "")
            frostTitle.isEnabled = false
            glassMenu.addItem(frostTitle)
        }
        for (label, value) in frostLevels {
            let item = NSMenuItem(title: label, action: prefs.glassStyle == .waterdrop ? #selector(selectFrost(_:)) : nil,
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = abs(prefs.frost - value) < 0.01 ? .on : .off
            item.indentationLevel = 1
            glassMenu.addItem(item)
        }
        glassItem.submenu = glassMenu
        menu.addItem(glassItem)

        menu.addItem(toggle("Dark Glass", prefs.darkGlass, #selector(toggleDark)))
        menu.addItem(toggle("Tint Glass with Album Colors", prefs.tintWithArtwork, #selector(toggleTint)))
        menu.addItem(.separator())
        menu.addItem(toggle("Show Music in Notch", prefs.showMusicActivity, #selector(toggleMusic)))
        menu.addItem(toggle("Show Agents in Notch", prefs.showAgentActivity, #selector(toggleAgents)))
        menu.addItem(toggle("Show Calls in Notch", prefs.showCallActivity, #selector(toggleCalls)))
        menu.addItem(toggle("Haptic Feedback", prefs.haptics, #selector(toggleHaptics)))
        menu.addItem(toggle("Stats Widget on Desktop", prefs.showStatsWidget, #selector(toggleStatsWidget)))
        let iconsItem = toggle("Move Desktop Icons Out of Its Way", prefs.keepIconsClear, #selector(toggleKeepIconsClear))
        iconsItem.indentationLevel = 1
        if !prefs.showStatsWidget { iconsItem.action = nil }
        menu.addItem(iconsItem)

        let delayItem = NSMenuItem(title: "Open Delay", action: nil, keyEquivalent: "")
        let delayMenu = NSMenu()
        for (label, value) in Self.delays {
            let item = NSMenuItem(title: label, action: #selector(selectDelay(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = abs(prefs.hoverDelay - value) < 0.01 ? .on : .off
            delayMenu.addItem(item)
        }
        delayItem.submenu = delayMenu
        menu.addItem(delayItem)

        let silenced = controller?.nowPlaying.silencedApps ?? []
        if !silenced.isEmpty { menu.addItem(.separator()) }
        for app in silenced {
            let item = NSMenuItem(title: "Turn \(app.name)’s Sound Back On", action: #selector(restoreSound(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = app.pid
            menu.addItem(item)
        }

        menu.addItem(.separator())
        if let usage = controller?.usage {
            let item = NSMenuItem(title: usage.isConnected ? "Disconnect Claude Usage Limits" : "Connect Claude Usage Limits…",
                                  action: #selector(toggleUsage), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        let welcomeItem = NSMenuItem(title: "Welcome & Permissions…", action: #selector(showWelcome), keyEquivalent: "")
        welcomeItem.target = self
        menu.addItem(welcomeItem)
    }

    static let delays: [(String, Double)] = [("Instant", 0.0), ("Short", 0.12), ("Medium", 0.3), ("Long", 0.6)]

    private func toggle(_ title: String, _ on: Bool, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = on ? .on : .off
        return item
    }

    @objc private func selectGlassStyle(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let style = GlassStyle(rawValue: raw) {
            prefs.glassStyle = style
        }
    }

    @objc private func selectFrost(_ sender: NSMenuItem) {
        if let value = sender.representedObject as? Double { prefs.frost = value }
    }

    @objc private func selectDelay(_ sender: NSMenuItem) {
        if let value = sender.representedObject as? Double { prefs.hoverDelay = value }
    }

    @objc private func toggleDark() { prefs.darkGlass.toggle() }
    @objc private func toggleTint() { prefs.tintWithArtwork.toggle() }
    @objc private func toggleMusic() { prefs.showMusicActivity.toggle() }
    @objc private func toggleAgents() { prefs.showAgentActivity.toggle() }
    @objc private func toggleCalls() { prefs.showCallActivity.toggle() }
    @objc private func toggleHaptics() { prefs.haptics.toggle() }
    @objc private func toggleStatsWidget() { prefs.showStatsWidget.toggle() }
    @objc private func toggleKeepIconsClear() { prefs.keepIconsClear.toggle() }
    @objc private func showWelcome() { welcome.show() }

    @objc private func restoreSound(_ sender: NSMenuItem) {
        if let pid = sender.representedObject as? Int { controller?.nowPlaying.restoreSound(pid: pid) }
    }

    @objc private func toggleUsage() {
        guard let usage = controller?.usage else { return }
        if usage.isConnected { usage.disconnect() } else { usage.connect() }
    }

    // MARK: Settings

    public func makeSettingsView() -> AnyView {
        guard let controller else { return AnyView(ToolOffView(name: name)) }
        return AnyView(NotchSettingsView(prefs: prefs, usage: controller.usage) { [weak self] in self?.welcome.show() })
    }
}

/// Glass Notch's settings: the same choices as its menu, in a form.
struct NotchSettingsView: View {
    @ObservedObject var prefs: Prefs
    @ObservedObject var usage: ClaudeUsageService
    let showWelcome: () -> Void

    var body: some View {
        Form {
            Section {
                if GlassSupport.liquidGlass {
                    Picker("Look", selection: $prefs.glassStyle) {
                        ForEach(GlassStyle.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if prefs.glassStyle == .waterdrop {
                        Picker("Frost", selection: $prefs.frost) {
                            Text("None").tag(0.0)
                            Text("Light").tag(0.7)
                            Text("Medium").tag(0.88)
                            Text("Full").tag(1.0)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                Toggle("Dark glass", isOn: $prefs.darkGlass)
                Toggle("Tint the glass with album colors", isOn: $prefs.tintWithArtwork)
                Picker("Open after hovering", selection: $prefs.hoverDelay) {
                    ForEach(NotchTool.delays, id: \.1) { label, value in Text(label).tag(value) }
                }
                Toggle("Haptic feedback", isOn: $prefs.haptics)
            } header: {
                Text("Glass")
            } footer: {
                if prefs.glassStyle == .waterdrop {
                    Text("Frost keeps text readable. None is bare water, like the pause button: more real, but harder to read over busy windows.")
                }
            }

            Section("In the notch") {
                Toggle("Music", isOn: $prefs.showMusicActivity)
                Toggle("Claude Code agents", isOn: $prefs.showAgentActivity)
                Toggle("Calls", isOn: $prefs.showCallActivity)
            }

            Section {
                Toggle("Pause and resume Firefox once to show its seek bar", isOn: $prefs.nudgeFirefox)
            } header: {
                Text("Now playing")
            } footer: {
                Text("Firefox doesn’t share a video’s length and position until it’s paused or resumed, so the seek bar stays empty at first. With this on, Glass Notch pauses and resumes it once (about 0.15 s) when a video starts. Also applies to Zen and LibreWolf.\n\nWhen several apps play, swipe the notch sideways with two fingers to switch between them. macOS lets macToys pause only the one that started last; the others can be silenced.")
            }

            Section {
                Toggle("Stats widget on the desktop", isOn: $prefs.showStatsWidget)
                Toggle("Move desktop icons out of its way", isOn: $prefs.keepIconsClear)
                    .disabled(!prefs.showStatsWidget)
            } header: {
                Text("Desktop")
            } footer: {
                Text("CPU and GPU temperature, memory and disk space, under your windows on every Space. Drag it anywhere; right-click it to hide it.")
            }

            Section {
                LabeledContent("Claude usage limits") {
                    Button(usage.isConnected ? "Disconnect" : "Connect…") {
                        if usage.isConnected { usage.disconnect() } else { usage.connect() }
                    }
                }
                LabeledContent("Permissions") {
                    Button("Welcome & Permissions…", action: showWelcome)
                }
            } footer: {
                Text("Usage limits (Pro, Max and Ultra plans) come from a small status line script in Claude Code’s settings, backed up first. No credentials are read.")
            }
        }
        .formStyle(.grouped)
    }
}
