import AppKit
import SwiftTerm

/// One shell in a pseudo-terminal. It keeps running while its tab is hidden or the panel is closed.
@MainActor
final class TerminalTab: NSObject, Identifiable, LocalProcessTerminalViewDelegate {
    let id = UUID()
    let view: LocalProcessTerminalView
    let directory: URL
    private(set) var title = Shell.name
    var onTitleChange: (() -> Void)?
    var onExit: ((TerminalTab) -> Void)?
    private var exited = false

    init(directory: URL, theme: TerminalTheme) {
        self.directory = directory
        view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 900, height: 260))
        super.init()
        view.processDelegate = self
        view.optionAsMetaKey = false   // ⌥ types characters such as # and €, as in Terminal and VS Code
        apply(theme)
        view.setCursorStyle(.blinkBar)
        view.startProcess(executable: Shell.path, args: [], environment: Shell.environment(),
                          execName: Shell.loginName, currentDirectory: directory.path)
    }

    func apply(_ theme: TerminalTheme) {
        view.font = theme.font
        view.nativeBackgroundColor = theme.background
        view.nativeForegroundColor = theme.foreground
        view.selectedTextBackgroundColor = theme.selection
        view.caretColor = theme.caret
        view.installColors(theme.palette)
    }

    /// Hangs up, as closing a Terminal window does: the shell and its jobs get SIGHUP.
    func hangUp() {
        let pid = view.process.shellPid
        if pid > 0 { kill(pid, SIGHUP) } else { view.terminate() }
    }

    /// ⌘K: drops the scrollback and asks the shell to clear the screen (⌃L), like Terminal's Clear.
    func clear() {
        view.clearScrollback()
        view.send(txt: "\u{0C}")
    }

    // MARK: LocalProcessTerminalViewDelegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        self.title = trimmed.isEmpty ? Shell.name : trimmed
        onTitleChange?()
    }

    func hostCurrentDirectoryUpdate(source: SwiftTerm.TerminalView, directory: String?) {}

    func processTerminated(source: SwiftTerm.TerminalView, exitCode: Int32?) {
        guard !exited else { return }
        exited = true
        onExit?(self)
    }
}
