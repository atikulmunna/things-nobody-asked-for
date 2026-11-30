import AppKit
import MacToysKit
import SwiftUI

/// Xcode Terminal (was GlassTerm): a VS Code-style ⌃` terminal docked to Xcode's window.
@MainActor
public final class TerminalTool: Tool {
    public let id = "terminal"
    public let name = "Xcode Terminal"
    public let summary = "A terminal docked to Xcode’s window, like VS Code’s, one set of tabs per project."
    public let shortcut: String? = "⌃`  ·  New ⌃⇧`"
    public private(set) var isRunning = false
    public var openSettings: (() -> Void)?

    private var panel: PanelController?

    public init() {}

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        Demo.applyAppearance()
        let panel = PanelController()
        self.panel = panel
        HotKeys.shared.onPress = { [weak self] action in
            switch action {
            case .toggle: self?.panel?.toggle()
            case .newTerminal: self?.panel?.newTerminal()
            }
        }
        Demo.run(panel)
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        HotKeys.shared.onPress = nil
        panel?.shutDown()
        panel = nil
    }

    public func prepareForQuit() {
        panel?.hangUpAll()
    }

    // MARK: Keys for the panel (macToys' main menu sends these here while the panel has the keyboard)

    public var hasKeyboard: Bool { panel?.hasKeyboard ?? false }
    public func newTerminalInPanel() { panel?.newTerminal() }
    public func killSelectedTab() { panel?.killSelectedTab() }
    public func clearTerminal() { panel?.clearTerminal() }

    // MARK: Menu bar

    public func populateMenu(_ menu: NSMenu) {
        guard let panel else { return }
        let xcodeRunning = Xcode.running != nil

        let toggle = item(panel.isOpen ? "Hide Terminal" : "Show Terminal", #selector(togglePanel), key: "`")
        toggle.keyEquivalentModifierMask = [.control]
        toggle.isEnabled = xcodeRunning
        menu.addItem(toggle)
        let new = item("New Terminal", #selector(newTerminal), key: "`")
        new.keyEquivalentModifierMask = [.control, .shift]
        new.isEnabled = xcodeRunning
        menu.addItem(new)
        if !xcodeRunning {
            let hint = NSMenuItem(title: "Works while Xcode is in front", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        }
        let positionItem = NSMenuItem(title: "Panel Position", action: nil, keyEquivalent: "")
        let positions = NSMenu()
        for position in PanelPosition.allCases {
            let entry = item(position.title, #selector(movePanel(_:)))
            entry.representedObject = position.rawValue
            entry.image = NSImage(systemSymbolName: position.symbol, accessibilityDescription: nil)
            entry.state = panel.position == position ? .on : .off
            positions.addItem(entry)
        }
        positionItem.submenu = positions
        menu.addItem(positionItem)
        menu.addItem(item("Automation Settings…", #selector(openAutomationSettings)))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    // Menus run before Xcode comes back to the front; wait for it, then show the panel there.
    @objc private func togglePanel() { afterMenuCloses { $0.panel?.toggle() } }
    @objc private func newTerminal() { afterMenuCloses { $0.panel?.newTerminal() } }

    private func afterMenuCloses(_ body: @escaping (TerminalTool) -> Void) {
        if let xcode = Xcode.running, !Xcode.isFrontmost(xcode) { xcode.activate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { body(self) }
    }

    @objc private func movePanel(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let position = PanelPosition(rawValue: raw) else { return }
        panel?.move(to: position)
    }

    @objc private func openAutomationSettings() { TerminalSettingsView.openAutomationSettings() }

    // MARK: Settings

    public func makeSettingsView() -> AnyView {
        guard let panel else { return AnyView(ToolOffView(name: name)) }
        return AnyView(TerminalSettingsView(position: panel.position) { [weak panel] in panel?.move(to: $0) })
    }
}

struct TerminalSettingsView: View {
    @State var position: PanelPosition
    let move: (PanelPosition) -> Void

    static func openAutomationSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Show, focus or hide the terminal") { Text("⌃`").monospaced() }
                LabeledContent("New terminal") { Text("⌃⇧`").monospaced() }
                LabeledContent("New tab, close tab, clear") { Text("⌘T  ⌘W  ⌘K").monospaced() }
                LabeledContent("Build, Run, Test, Stop in Xcode") { Text("⌘B  ⌘R  ⌘U  ⌘.").monospaced() }
            } header: {
                Text("Shortcuts")
            } footer: {
                Text("The shortcuts work while Xcode is in front, so ⌃` still reaches VS Code and other apps.")
            }

            Section("Panel") {
                Picker("Dock the panel", selection: $position) {
                    ForEach(PanelPosition.allCases, id: \.self) { position in
                        Label(position.title, systemImage: position.symbol).tag(position)
                    }
                }
                .onChange(of: position) { _, newValue in move(newValue) }
            }

            Section {
                LabeledContent("Automation") {
                    Button("Open Automation Settings…") { Self.openAutomationSettings() }
                }
            } header: {
                Text("Permissions")
            } footer: {
                Text("Xcode Terminal asks Xcode which project is open, so each terminal starts in that project’s folder, and passes ⌘B, ⌘R, ⌘U and ⌘. on to Xcode. macOS asks once; allow macToys to control Xcode.")
            }
        }
        .formStyle(.grouped)
    }
}
