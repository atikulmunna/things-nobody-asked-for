import AppKit

/// Switches for trying GlassTerm from a script:
///   GLASSTERM_OPEN=1          open the panel on Xcode's front window shortly after launch,
///                             without taking the keyboard (so a test run never eats keystrokes)
///   GLASSTERM_TYPE="ls -la"   then type this command into the first terminal
///   GLASSTERM_POSITION=bottom|top|left|right   dock the panel there (test runs keep their own
///                             settings, so this never changes your saved position)
///   GLASSTERM_APPEARANCE=dark|light
///   GLASSTERM_TRACE=1         log what GlassTerm sees to stderr
///   GLASSTERM_RENDERTEST=1    draw a standalone panel behind every other window (nothing shows
///                             on screen, Xcode isn't needed), print its window number, quit after
///                             8 s; capture it with `screencapture -o -l<number>`
@MainActor
enum Demo {
    private static let env = ProcessInfo.processInfo.environment

    static var isOn: Bool { env["GLASSTERM_OPEN"] == "1" || env["GLASSTERM_RENDERTEST"] == "1" }

    static func applyAppearance() {
        switch env["GLASSTERM_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
    }

    private static var renderTestWindow: NSWindow?
    private static var renderTestTab: TerminalTab?

    static func run(_ panel: PanelController) {
        if env["GLASSTERM_RENDERTEST"] == "1" { renderTest(); return }
        guard isOn else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            if let position = env["GLASSTERM_POSITION"].flatMap(PanelPosition.init) { panel.move(to: position) }
            panel.open(focus: false)
            if let command = env["GLASSTERM_TYPE"] { typeWhenReady(command + "\r", into: panel, attempts: 40) }
        }
    }

    private static func renderTest() {
        let model = PanelModel()
        model.project = "~/Developer/GlassTerm"
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let theme = XcodeTheme.load(dark: dark)
        let tab = TerminalTab(directory: URL(fileURLWithPath: NSHomeDirectory()), theme: theme)
        model.tabs = [PanelModel.Tab(id: tab.id, title: tab.title)]
        model.selected = tab.id
        let content = PanelContentView(model: model)
        content.setBackground(theme.background)
        content.setTerminal(tab.view)
        let window = TerminalPanel()
        window.contentView = content
        window.level = .normal
        window.setFrame(NSRect(x: 120, y: 160, width: 900, height: 280), display: true)
        window.orderBack(nil)
        renderTestWindow = window
        renderTestTab = tab
        print("window \(window.windowNumber)")
        fflush(stdout)
        let command = env["GLASSTERM_TYPE"] ?? "echo GlassTerm render test"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { tab.view.send(txt: command + "\r") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            tab.hangUp()
            exit(0)
        }
    }

    /// The first terminal appears only after Xcode answers (and after the Automation prompt, the
    /// first time), so wait for it, then give the shell a moment to print its prompt.
    private static func typeWhenReady(_ text: String, into panel: PanelController, attempts: Int) {
        guard attempts > 0 else { return }
        if panel.selectedTab != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { panel.typeForDemo(text) }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                typeWhenReady(text, into: panel, attempts: attempts - 1)
            }
        }
    }
}

extension PanelController {
    func typeForDemo(_ text: String) {
        selectedTab?.view.send(txt: text)
    }
}
