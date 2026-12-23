import AppKit
import SwiftUI

struct RingSettingsView: View {
    let tool: RingTool
    @ObservedObject var store: Store

    var body: some View {
        Form {
            Section {
                if store.pins.isEmpty {
                    Text("Nothing pinned yet").foregroundStyle(.secondary)
                }
                ForEach(store.pins, id: \.id) { pin in
                    PinRow(pin: pin) { tool.ring?.remove(pin) }
                }
                Button("Pin App or Folder…") { tool.choosePins() }
            } header: {
                Text("Pinned")
            } footer: {
                Text("Rest the pointer on the edge of the screen to open the ring. Drag apps, folders or files onto it to pin them. Hold one for a moment, then drag it to move it anywhere, or off the ring to remove it.")
            }

            Section {
                ForEach(WheelTool.available, id: \.self) { action in
                    Toggle(action.title, isOn: Binding { store.tools.contains(action) } set: { _ in store.toggle(action) })
                        .disabled(!store.canToggle(action))
                }
            } header: {
                Text("Quick actions")
            } footer: {
                Text("The inner wheel holds up to \(WheelTool.limit). Turn one off to add another. Hold one on the wheel, then drag it to rearrange them. Empty Trash and Quit Background Apps ask before they do anything; scroll over Keyboard Light to change its brightness.")
            }

            Section {
                Picker("Style", selection: $store.style) {
                    ForEach(GlassStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Frost", selection: $store.frost) {
                    Text("Light").tag(0.2)
                    Text("Medium").tag(0.6)
                    Text("Full").tag(1.0)
                }
                .pickerStyle(.segmented)
                .disabled(store.style == .clear)
                Picker("Appearance", selection: $store.theme) {
                    ForEach(GlassTheme.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Hide the outer ring, so pins float on the screen", isOn: $store.floating)
            } header: {
                Text("Glass")
            } footer: {
                Text("Like the Dock softens what’s behind it, Waterdrop is a clear, glossy lens that bends it, Frosted is a milky pane, and Clear shows it sharp, with a bright edge. With the outer ring hidden, the style shows only on the inner wheel and the edge.")
            }

            Section("Edge") {
                Picker("Side", selection: $store.onLeft) {
                    Text("Right").tag(false)
                    Text("Left").tag(true)
                }
                .pickerStyle(.segmented)
                Picker("Length", selection: $store.edgeLength) {
                    ForEach(EdgeLength.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("When closed", selection: $store.edgeLook) {
                    ForEach(EdgeLook.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Open after", selection: $store.delay) {
                    Text("No delay").tag(0.0)
                    Text("Short").tag(0.12)
                    Text("Medium").tag(0.3)
                    Text("Long").tag(0.6)
                }
                Toggle("Haptic feedback", isOn: $store.haptics)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 470, minHeight: 400)
    }
}

private struct PinRow: View {
    let pin: Pin
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: pin.path))
                .resizable()
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(pin.title)
                if !FileManager.default.fileExists(atPath: pin.path) {
                    Text("Missing").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button(action: remove) {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Unpin \(pin.title)")
        }
    }
}
