import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

struct SettingsView: View {
    @ObservedObject var prefs: Prefs
    let store: ClipStore
    @ObservedObject var screenshots: ScreenshotWatcher

    @State private var trusted = Accessibility.isTrusted
    @State private var floatingThumbnail = ScreenshotWatcher.floatingThumbnail
    @State private var shortcutConflict: String?
    @State private var confirmingClear = false
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section("Shortcuts") {
                LabeledContent("Clipboard history") {
                    ShortcutRecorder(combo: $prefs.hotKey, fallback: .default, other: prefs.emojiHotKey)
                }
                LabeledContent("Emoji") {
                    ShortcutRecorder(combo: $prefs.emojiHotKey, fallback: .defaultEmoji, other: prefs.hotKey)
                }
                if let shortcutConflict {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(shortcutConflict, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open Keyboard Settings…") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            }

            Section {
                Toggle("Copy new screenshots to the clipboard", isOn: $prefs.copyScreenshots)
                Toggle("Also copy the file path with each screenshot", isOn: $prefs.copyScreenshotPaths)
                    .disabled(!prefs.copyScreenshots)
                if prefs.copyScreenshots && screenshots.accessDenied {
                    LabeledContent {
                        Button("Open Privacy Settings…") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    } label: {
                        Label("macToys can’t see \(screenshots.folder.lastPathComponent)", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                Toggle("Show floating thumbnail", isOn: $floatingThumbnail)
                    .onChange(of: floatingThumbnail) { _, show in ScreenshotWatcher.floatingThumbnail = show }
            } header: {
                Text("Screenshots")
            } footer: {
                Text("Like Windows: every screenshot is saved to \(screenshots.folder.lastPathComponent) and also copied, ready to paste into WhatsApp or anywhere else, with its file path right under it in the history. macOS saves a screenshot only once its floating thumbnail goes away, so turn the thumbnail off to paste right away. (This is macOS’s own setting, also in the Screenshot app’s Options.)")
            }

            Section {
                Toggle("Paste into the app you’re typing in", isOn: $prefs.autoPaste)
                LabeledContent("Device Control and Data Access") {
                    if trusted {
                        Label("Allowed", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button("Allow…") {
                            Accessibility.requestTrust()
                            Accessibility.openSettings()
                        }
                        .buttonStyle(.glassProminent)
                    }
                }
            } header: {
                Text("Pasting")
            } footer: {
                Text("Clipboard History presses ⌘V for you and opens next to the text cursor, which macOS only allows with Device Control and Data Access (Privacy & Security). Without it, picking an item copies it.")
            }

            Section("Panel") {
                Picker("Open next to", selection: $prefs.position) {
                    ForEach(PanelPosition.allCases) { Text($0.title).tag($0) }
                }
            }

            Section {
                Picker("Keep up to", selection: $prefs.historyLimit) {
                    ForEach([25, 50, 100, 200], id: \.self) { Text("\($0) items").tag($0) }
                }
                Toggle("Keep history when the Mac restarts", isOn: $prefs.persistHistory)
                Toggle("Pause recording", isOn: $prefs.paused)
                HStack {
                    Spacer()
                    Button("Clear History…", role: .destructive) { confirmingClear = true }
                }
            } header: {
                Text("History")
            } footer: {
                Text("As on Windows, history is cleared when the Mac restarts, unless you keep it; pinned items always stay. Glass Notch shows this same history. Passwords are never recorded (password managers mark them as secret), though they still paste with ⌘V. History stays on this Mac.")
            }

        }
        .formStyle(.grouped)
        .frame(minWidth: 470, minHeight: 400)
        .onReceive(ticker) { _ in
            trusted = Accessibility.isTrusted
            floatingThumbnail = ScreenshotWatcher.floatingThumbnail
            shortcutConflict = Self.conflictWarning(prefs.hotKey) ?? Self.conflictWarning(prefs.emojiHotKey)
        }
        .onAppear {
            shortcutConflict = Self.conflictWarning(prefs.hotKey) ?? Self.conflictWarning(prefs.emojiHotKey)
        }
        .confirmationDialog("Clear clipboard history?", isPresented: $confirmingClear) {
            Button("Clear History", role: .destructive) { store.clearUnpinned() }
        } message: {
            Text("Everything except pinned items will be removed.")
        }
    }
}

extension SettingsView {
    /// What to say when a shortcut is also one of macOS's, or nil when it works as it is.
    static func conflictWarning(_ combo: KeyCombo) -> String? {
        SystemShortcuts.conflict(with: combo).map {
            "macOS uses this shortcut for “\($0)” and gets it first. Pick another, or turn macOS’s off in Keyboard Shortcuts › Spotlight."
        }
    }
}

/// Click, then type a shortcut. Esc cancels.
struct ShortcutRecorder: View {
    @Binding var combo: KeyCombo
    let fallback: KeyCombo
    /// The other shortcut, which this one can't duplicate.
    let other: KeyCombo
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            if recording {
                Button("Type shortcut…") { stop() }
                    .buttonStyle(.glassProminent)
            } else {
                Button(combo.displayString) { start() }
                    .buttonStyle(.glass)
            }
            if combo != fallback && !recording {
                Button {
                    combo = fallback
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .help("Reset to \(fallback.displayString)")
            }
        }
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        // Free the shortcuts so the current one can be typed again.
        HotKeyCenter.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == UInt16(kVK_Escape), modifiers.isEmpty {
                stop()
            } else if let newCombo = KeyCombo(event: event), newCombo != other {
                combo = newCombo
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard recording else { return }
        recording = false
        HotKeyCenter.shared.resume()
    }
}
