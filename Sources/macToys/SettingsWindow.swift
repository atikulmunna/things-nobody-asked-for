import AppKit
import MacToysKit
import SwiftUI

@MainActor
final class SettingsWindowController {
    fileprivate var window: NSWindow?
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
    }

    /// Shows Settings, on `page` if given.
    func show(page: AppModel.Page?) {
        if let page { model.page = page }
        if window == nil {
            // The window's content view always fills it; the pages scroll inside.
            let content = NSHostingView(rootView: SettingsRoot(model: model))
            content.sizingOptions = []
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 640),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "macToys"
            window.contentView = content
            // A real toolbar gives the title (and the back button) a bar of its own, so pages
            // scroll under it instead of under bare title text.
            window.toolbar = NSToolbar(identifier: "macToysSettings")
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 720, height: 520)
            window.setFrameAutosaveName("macToysSettings")
            if !window.setFrameUsingName("macToysSettings") { window.center() }
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }
}

extension SettingsWindowController {
    /// Test aid (MACTOYS_CLICK): a mouse click through the normal event path.
    func click(at topLeftPoint: CGPoint) {
        guard let window else { return }
        let location = NSPoint(x: topLeftPoint.x, y: window.frame.height - topLeftPoint.y)
        for (type, delay) in [(NSEvent.EventType.leftMouseDown, 0.0), (.leftMouseUp, 0.08)] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                Timing.mark("posting \(type == .leftMouseDown ? "mouse down" : "mouse up")")
                guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                NSApp.postEvent(event, atStart: false)
            }
        }
    }
}

/// PowerToys-style Settings: General, then a page per tool.
struct SettingsRoot: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(selection: $model.page) {
                Label("General", systemImage: "gearshape")
                    .tag(AppModel.Page.general)
                Section("Tools") {
                    ForEach(model.tools, id: \.id) { tool in
                        Label {
                            Text(tool.name)
                        } icon: {
                            Image(nsImage: model.icon(for: tool.id))
                                .resizable()
                                .frame(width: 20, height: 20)
                        }
                        .tag(AppModel.Page.tool(tool.id))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 210, max: 260)
        } detail: {
            switch model.page {
            case .general:
                GeneralPage(model: model)
            case .tool(let id):
                if let tool = model.tool(id) {
                    ToolPage(model: model, tool: tool)
                        .id("\(id)-\(model.revision)")
                }
            }
        }
    }
}

/// A tool's icon, name, description and on/off switch above its own settings.
private struct ToolPage: View {
    @ObservedObject var model: AppModel
    let tool: any Tool

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                Image(nsImage: model.icon(for: tool.id))
                    .resizable()
                    .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tool.name)
                        .font(.system(size: 17, weight: .semibold))
                    Text(tool.summary)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                Spacer(minLength: 12)
                Toggle("Enable \(tool.name)", isOn: Binding {
                    tool.isRunning
                } set: { model.setEnabled(tool, $0) })
                .toggleStyle(.switch)
                .labelsHidden()
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 14)
            Divider()
            // A tool's form asks for its whole content height; let it scroll in whatever is left
            // instead, or it pushes the window's content (sidebar included) out of view.
            tool.makeSettingsView()
                .frame(minHeight: 0, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { Timing.mark("tool page appeared") }
        .navigationTitle(tool.name)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    model.page = .general
                } label: {
                    Label("General", systemImage: "chevron.left")
                }
                .help("Back to General (⌘[)")
                .keyboardShortcut("[", modifiers: .command)
            }
        }
    }
}

/// The overview: every tool with its switch, plus launch at login and permissions.
private struct GeneralPage: View {
    @ObservedObject var model: AppModel
    @State private var accessibility = SystemPermissions.accessibility
    @State private var screenRecording = SystemPermissions.screenRecording
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("macToys")
                            .font(.system(size: 17, weight: .semibold))
                        Text("Small tools that make the Mac work the way you want, like PowerToys on Windows. Switch each one on or off here; they all live behind the menu bar icon.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                        Text("Version \(version)")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 4)
                UpdateBanner(updater: model.updater)
            }

            Section("Tools") {
                ForEach(model.tools, id: \.id) { tool in
                    ToolRow(model: model, tool: tool)
                }
            }

            Section {
                Toggle("Open macToys at login", isOn: Binding {
                    model.launchesAtLogin
                } set: { model.setLaunchesAtLogin($0) })
            }

            UpdateSettings(updater: model.updater)

            Section {
                PermissionRow(title: "Device Control and Data Access",
                              detail: "Pasting from Clipboard History and Glass Notch, pinning windows, ending calls",
                              granted: accessibility, allow: SystemPermissions.requestAccessibility)
                PermissionRow(title: "Screen Recording",
                              detail: "Keeping pinned windows in front, Glass Notch’s Capture Area and Capture Text",
                              granted: screenRecording, allow: SystemPermissions.requestScreenRecording)
            } header: {
                Text("Permissions")
            } footer: {
                Text("macOS asks for the rest when a tool first needs it: your Desktop folder for screenshots, and control of Xcode (Xcode Terminal) and Finder (the stats widget moving desktop icons).")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
        .onReceive(ticker) { _ in
            accessibility = SystemPermissions.accessibility
            screenRecording = SystemPermissions.screenRecording
        }
    }
}

/// At the top of General while a new release is waiting, and while it installs.
private struct UpdateBanner: View {
    @ObservedObject var updater: Updater

    var body: some View {
        switch updater.state {
        case .available(let release):
            row(title: "macToys \(release.version) is available",
                detail: release.notes.isEmpty ? "You have \(Updater.currentVersion)." : release.notes) {
                Link("What's New", destination: release.page)
                Button("Install") { Task { await updater.install() } }
                    .buttonStyle(.glassProminent)
            }
        case .downloading(let fraction):
            row(title: "Downloading the update…", detail: "\(Int(fraction * 100))%") {
                ProgressView(value: fraction).frame(width: 110)
            }
        case .installing:
            row(title: "Installing the update…", detail: "macToys quits and reopens by itself.") {
                ProgressView().controlSize(.small)
            }
        default:
            EmptyView()
        }
    }

    private func row(title: String, detail: String, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.vertical, 3)
    }
}

/// Settings › General › Updates: the version, a check button, and automatic checks.
private struct UpdateSettings: View {
    @ObservedObject var updater: Updater
    @AppStorage("checkForUpdates") private var automatic = true

    var body: some View {
        Section {
            LabeledContent("macToys \(Updater.currentVersion)") {
                switch updater.state {
                case .available(let release):
                    Button("Install \(release.version)") { Task { await updater.install() } }
                        .buttonStyle(.glassProminent)
                case .downloading(let fraction):
                    ProgressView(value: fraction).frame(width: 120)
                case .checking, .installing:
                    ProgressView().controlSize(.small)
                default:
                    Button("Check for Updates") { Task { await updater.check() } }
                }
            }
            Toggle("Check for updates automatically", isOn: $automatic)
        } header: {
            Text("Updates")
        } footer: {
            Text(status)
        }
    }

    private var status: String {
        switch updater.state {
        case .upToDate: "You have the latest version."
        case .available(let release): "macToys \(release.version) is available. It installs and reopens in a few seconds, and your settings stay as they are."
        case .downloading: "Downloading…"
        case .installing: "Installing. macToys reopens by itself."
        case .failed(let reason): reason
        default: "macToys looks for a new release on GitHub once a day and lets you know when there is one. Nothing about you or your Mac is sent."
        }
    }
}

private struct ToolRow: View {
    @ObservedObject var model: AppModel
    let tool: any Tool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            // Everything but the switch opens the tool's page.
            Button {
                Timing.mark("arrow button action")
                model.page = .tool(tool.id)
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    Image(nsImage: model.icon(for: tool.id))
                        .resizable()
                        .frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(tool.name).font(.system(size: 13, weight: .semibold))
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
                        }
                        Text(tool.summary)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                        if let shortcut = tool.shortcut {
                            Text(shortcut)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open \(tool.name) settings")
            Toggle("Enable \(tool.name)", isOn: Binding {
                tool.isRunning
            } set: { model.setEnabled(tool, $0) })
            .toggleStyle(.switch)
            .labelsHidden()
        }
        .padding(.vertical, 2)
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

/// MACTOYS_TIMING=1: when things happen in Settings, on stderr.
enum Timing {
    static let isOn = ProcessInfo.processInfo.environment["MACTOYS_TIMING"] != nil
    static func mark(_ what: String) {
        guard isOn else { return }
        FileHandle.standardError.write(Data(String(format: "macToys timing %.3f %@\n", ProcessInfo.processInfo.systemUptime, what).utf8))
    }
}
