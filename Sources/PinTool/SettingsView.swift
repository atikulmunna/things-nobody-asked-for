import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

struct SettingsView: View {
    @ObservedObject var prefs: Prefs
    let manager: PinManager

    @State private var accessibility = Permissions.accessibility
    @State private var screenRecording = Permissions.screenRecording
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            if !(accessibility && screenRecording) { permissions }

            Section("Border") {
                BorderPreview(prefs: prefs)
                Toggle("Show a border around pinned windows", isOn: $prefs.showBorder)
                Group {
                    LabeledContent("Color") { ColorSwatches(prefs: prefs) }
                    LabeledContent("Thickness") {
                        HStack(spacing: 10) {
                            Slider(value: Binding { prefs.borderWidth } set: { prefs.borderWidth = $0.rounded() }, in: Prefs.thicknessRange)
                                .frame(width: 200)
                            Text("\(Int(prefs.borderWidth)) pt")
                                .monospacedDigit()
                                .frame(width: 40, alignment: .trailing)
                        }
                    }
                    LabeledContent("Opacity") {
                        HStack(spacing: 10) {
                            Slider(value: Binding { prefs.borderOpacity } set: { prefs.borderOpacity = ($0 * 20).rounded() / 20 }, in: 0.2...1)
                                .frame(width: 200)
                            Text("\(Int((prefs.borderOpacity * 100).rounded()))%")
                                .monospacedDigit()
                                .frame(width: 40, alignment: .trailing)
                        }
                    }
                    Toggle("Rounded corners", isOn: $prefs.roundedCorners)
                }
                .disabled(!prefs.showBorder)
            }

            Section("Shortcut") {
                LabeledContent("Pin or unpin the active window") {
                    ShortcutRecorder(combo: $prefs.hotKey, fallback: .default)
                }
            }

            Section {
                Toggle("Show pinned windows on every Space, over full-screen apps too", isOn: $prefs.followSpaces)
                Toggle("Play a sound when pinning and unpinning", isOn: $prefs.playSounds)
            } footer: {
                Text("A window belongs to one Space. With this on, when you switch to another desktop or a full-screen app, the pinned window’s live view comes with you and stays on top. Click it to go back to the real window. Some apps pause redrawing windows you can’t see, such as a video in a browser.")
            }

            if accessibility && screenRecording { permissions }
        }
        .formStyle(.grouped)
        .frame(minWidth: 470, minHeight: 400)
        .onReceive(ticker) { _ in
            accessibility = Permissions.accessibility
            let recording = Permissions.screenRecording
            if recording && !screenRecording { manager.startCaptures() }
            screenRecording = recording
        }
    }

    private var permissions: some View {
        Section {
            PermissionRow(title: "Device Control and Data Access", detail: "Finds the window you’re using and brings it forward",
                          granted: accessibility) {
                Permissions.requestAccessibility()
                Permissions.openAccessibilitySettings()
            }
            PermissionRow(title: "Screen Recording", detail: "Keeps the pinned window in view over other apps",
                          granted: screenRecording) {
                Permissions.requestScreenRecording()
                // Give the system prompt a moment; System Settings opening at once would hide it.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Permissions.openScreenRecordingSettings() }
            }
        } header: {
            Text("Permissions")
        } footer: {
            Text("macOS doesn’t let one app lift another app’s window above the rest. So while you work in other apps, Always on Top covers the pinned window with a live view of it. Click it to use the real window; scrolling works without clicking. The live view is only drawn on screen, never recorded or saved.")
    }
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let allow: () -> Void

    var body: some View {
        LabeledContent {
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Button("Allow…", action: allow)
                    .buttonStyle(.glassProminent)
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The accent colour, Apple's system colours, and a colour well for anything else.
private struct ColorSwatches: View {
    @ObservedObject var prefs: Prefs

    var body: some View {
        VStack(alignment: .trailing, spacing: 5) {
            HStack(spacing: 6) {
                swatch(Color(nsColor: .controlAccentColor), selected: prefs.useAccentColor, help: "Accent color") {
                    prefs.useAccentColor = true
                }
                Divider().frame(height: 16)
                ForEach(Prefs.presets, id: \.hex) { preset in
                    swatch(Color(nsColor: NSColor(hex: preset.hex) ?? .systemBlue),
                           selected: !prefs.useAccentColor && prefs.borderHex == preset.hex, help: preset.name) {
                        prefs.useAccentColor = false
                        prefs.borderHex = preset.hex
                    }
                }
                ColorPicker("Custom color", selection: custom, supportsOpacity: false)
                    .labelsHidden()
                    .help("Any color")
            }
            Text(selectionName)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private var selectionName: String {
        if prefs.useAccentColor { return "Accent color, from System Settings" }
        return Prefs.presets.first { $0.hex == prefs.borderHex }?.name ?? "Custom \(prefs.borderHex)"
    }

    private var custom: Binding<Color> {
        Binding {
            Color(nsColor: prefs.useAccentColor ? .controlAccentColor : (NSColor(hex: prefs.borderHex) ?? .systemBlue))
        } set: { color in
            prefs.useAccentColor = false
            prefs.borderHex = NSColor(color).hexString
        }
    }

    private func swatch(_ color: Color, selected: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .overlay(Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 0.5))
                .frame(width: 16, height: 16)
                .padding(3)
                .overlay {
                    if selected { Circle().strokeBorder(.primary.opacity(0.8), lineWidth: 1.5) }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Two little windows, the front one pinned, drawn with the current border settings.
private struct BorderPreview: View {
    @ObservedObject var prefs: Prefs
    private let radius: CGFloat = 12

    var body: some View {
        let width = CGFloat(prefs.borderWidth)
        ZStack {
            MockWindow(title: "Notes", radius: radius, lines: [0.85, 0.6, 0.75])
                .frame(width: 180, height: 100)
                .offset(x: -70, y: -12)
            MockWindow(title: "Pinned", radius: radius, lines: [0.5, 0.9, 0.7])
                .frame(width: 180, height: 100)
                .overlay {
                    if prefs.showBorder {
                        RoundedRectangle(cornerRadius: prefs.roundedCorners ? radius + width : 0, style: .circular)
                            .strokeBorder(Color(nsColor: prefs.borderColor), lineWidth: width)
                            .padding(-width)
                    }
                }
                .offset(x: 60, y: 14)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 150)
        .accessibilityHidden(true)
    }
}

private struct MockWindow: View {
    let title: String
    let radius: CGFloat
    let lines: [CGFloat]

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .circular)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18),
                         Color(red: 0.16, green: 0.78, blue: 0.25)], id: \.self) { color in
                    Circle().fill(color).frame(width: 8, height: 8)
                }
                Spacer()
                Text(title)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Color.clear.frame(width: 34, height: 1)
            }
            .padding(.horizontal, 9)
            .frame(height: 22)
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, fraction in
                    Capsule().fill(.quaternary).frame(width: 150 * fraction, height: 6)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            Spacer(minLength: 0)
        }
        .background(shape.fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(shape.strokeBorder(.separator, lineWidth: 0.5))
        .clipShape(shape)
        .compositingGroup()
        .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
    }
}

/// Click, then type a shortcut. Esc cancels.
struct ShortcutRecorder: View {
    @Binding var combo: KeyCombo
    let fallback: KeyCombo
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
        // Free the shortcut so the current one can be typed again.
        HotKeyCenter.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == UInt16(kVK_Escape), modifiers.isEmpty {
                stop()
            } else if let newCombo = KeyCombo(event: event) {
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
