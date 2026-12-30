import JunkDroidCore
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel
    @Bindable var updater: Updater
    @State private var isDropping = false

    /// The droid takes the stage while it works; otherwise it sits in the bottom bar.
    private var onStage: Bool { [.cleaning, .undoing, .done].contains(model.phase) }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                HeaderBar(model: model, updater: updater)
                ZStack {
                    if model.phase == .scanning {
                        ScanningView(model: model).transition(.opacity)
                    } else {
                        page.transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                UpdateBar(updater: updater)
                FooterBar(model: model)
            }
            .alert("JunkDroid \(updater.found?.version ?? "") is available", isPresented: $updater.asks) {
                Button("Install and Reopen") { Task { await updater.install() } }
                Button("What's New") { if let page = updater.found?.page { NSWorkspace.shared.open(page) } }
                Button("Later", role: .cancel) {}
            } message: {
                Text("You have \(updater.running.version). \(updater.found?.notes ?? "")\n\nJunkDroid quits and reopens by itself.")
            }
            .opacity(onStage ? 0 : 1)
            .scaleEffect(onStage ? 0.96 : 1)
            .blur(radius: onStage ? 8 : 0)
            .allowsHitTesting(!onStage)
            if onStage {
                CleaningScene(model: model)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .overlay {
            if isDropping {
                RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(model.page.theme.accent, lineWidth: 3)
            }
        }
        .background(.black)
        .ignoresSafeArea()
        .tint(model.page.theme.accent)
        .environment(\.theme, model.page.theme)
        .alert("Delete \(model.engine.rawValue)'s unused build cache?", isPresented: $model.isConfirmingDocker) {
            Button("Delete \(model.dockerUnused.fileSize)", role: .destructive) { model.clearDocker() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(model.engine.rawValue) deletes it for good, so it won't be in the Trash and can't be undone. Images, containers and volumes stay. Your next builds will take longer.")
        }
        .dropDestination(for: URL.self) { urls, _ in model.drop(urls) } isTargeted: { isDropping = $0 }
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .caches: CachesPage(model: model)
        case .leftovers: LeftoversPage(model: model)
        case .docker: DockerPage(model: model)
        case .uninstall: UninstallPage(model: model)
        }
    }
}

// MARK: Bars

private struct HeaderBar: View {
    @Bindable var model: AppModel
    var updater: Updater
    @State private var showsSettings = false

    var body: some View {
        ZStack {
            TabStrip(pages: model.pages, page: $model.page)
            HStack(spacing: 14) {
                Spacer()
                Button { model.rescan() } label: { Label("Scan again", systemImage: "arrow.clockwise") }
                    .help("Scan again (⌘R)")
                    .disabled(model.phase != .ready)
                Button { showsSettings.toggle() } label: { Label("Settings", systemImage: "slider.horizontal.3") }
                    .help("Keep list, permissions and updates")
                    .popover(isPresented: $showsSettings, arrowEdge: .bottom) { SettingsPopover(model: model, updater: updater) }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
    }
}

/// Tabs with a pill that slides to the chosen one.
private struct TabStrip: View {
    var pages: [AppModel.Page]
    @Binding var page: AppModel.Page
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 2) {
            ForEach(pages) { item in
                let isChosen = item == page
                Button { withAnimation(.spring(duration: 0.35, bounce: 0.25)) { page = item } } label: {
                    Text(item.rawValue)
                        .font(.system(size: 12, weight: isChosen ? .semibold : .medium))
                        .foregroundStyle(isChosen ? Color.black : Color.white.opacity(0.65))
                        .padding(.horizontal, 14).padding(.vertical, 5)
                        .background { if isChosen { Capsule().fill(item.theme.accent).matchedGeometryEffect(id: "pill", in: pill) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.08), in: .capsule)
    }
}

/// One line above the footer: a new version, how far its download is, or how looking for one went.
private struct UpdateBar: View {
    var updater: Updater
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            if let progress = updater.progress {
                HStack(spacing: 10) {
                    Text(progress.text)
                    ProgressView(value: progress.share).tint(theme.accent)
                }
                .modifier(Line())
            } else if let notice = updater.notice {
                HStack(spacing: 10) {
                    Image(systemName: notice.offersUpdate ? "arrow.down.circle.fill" : notice.isProblem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(notice.isProblem ? AnyShapeStyle(.secondary) : AnyShapeStyle(theme.accent))
                    Text(notice.text).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if notice.offersUpdate { Button("Update…") { updater.asks = true }.controlSize(.small) }
                    Button { updater.notice = nil } label: { Label("Dismiss", systemImage: "xmark").labelStyle(.iconOnly) }
                        .buttonStyle(.borderless).help("Dismiss")
                }
                .modifier(Line())
                .task(id: notice) {
                    // Good news leaves by itself. An offer or a problem waits to be read.
                    guard !notice.offersUpdate, !notice.isProblem else { return }
                    try? await Task.sleep(for: .seconds(6))
                    if !Task.isCancelled { updater.notice = nil }
                }
            }
        }
        .animation(.snappy, value: updater.notice)
        .animation(.snappy, value: updater.progress == nil)
    }

    private struct Line: ViewModifier {
        func body(content: Content) -> some View {
            content
                .font(.system(size: 12))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color.white.opacity(0.08), in: .rect(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 16).padding(.top, 6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

private struct FooterBar: View {
    var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            DroidView(mood: model.phase == .scanning ? .scanning : .idle, since: model.phaseSince,
                      look: model.canClean ? CGPoint(x: 0.8, y: 0) : .zero)
                .frame(height: 46)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .contentTransition(.numericText())
            .animation(.snappy, value: title)
            Spacer()
            Button(action: model.clean) {
                MainButtonLabel(text: model.page == .uninstall ? "Uninstall" : model.page == .docker ? "Clear…" : "Clean", isEnabled: model.canClean).frame(minWidth: 64)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(!model.canClean)
            .help(model.page == .docker ? "Deletes \(model.engine.rawValue)'s unused build cache for good" : "Moves the selected items to the Trash")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var title: String {
        if model.phase == .scanning { return "Looking around…" }
        if model.page == .docker {
            return switch model.docker {
            case .ready(let unused, _): unused > 0 ? "\(unused.fileSize) unused" : "Nothing to clear"
            case .failed: "Can't see the build cache"
            case .notRunning, nil: "\(model.engine.rawValue) isn't open"
            }
        }
        if model.pickedCount == 0 { return "Nothing selected" }
        return "\(model.pickedBytes.fileSize) selected"
    }

    private var detail: String {
        if model.phase == .scanning { return "Only reading, nothing is changed" }
        if model.page == .docker { return model.dockerUnused > 0 ? "Deleted for good, not moved to the Trash" : "Only the build cache can be cleared here" }
        return model.pickedCount == 0 ? "Pick something for me to eat" : "\(model.pickedCount) \(model.pickedCount == 1 ? "item" : "items") will go to the Trash"
    }
}

/// Black on the coloured button. The button turns grey when it's off or the window is in the background,
/// and black would disappear on that.
struct MainButtonLabel: View {
    var text: String
    var isEnabled = true
    @Environment(\.controlActiveState) private var activeState

    var body: some View {
        Text(text).fontWeight(.semibold)
            .foregroundStyle(!isEnabled ? Color.white.opacity(0.35) : activeState == .inactive ? Color.white.opacity(0.8) : .black)
    }
}

private struct SettingsPopover: View {
    @Bindable var model: AppModel
    @Bindable var updater: Updater

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Never touch").font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(model.builtInKeep, id: \.self) { url in row(url.path, removable: false) }
                ForEach(model.kept, id: \.self) { path in row(path, removable: true) }
            }
            Text("Right-click any item to add it here.").font(.caption).foregroundStyle(.secondary)
            Divider()
            Toggle("Look in protected app folders", isOn: $model.includeProtected)
            Text("Sandboxed apps keep their files there. Finding their leftovers needs Full Disk Access, which lets JunkDroid read everything on this Mac. Nothing it reads leaves it.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if model.includeProtected, !model.hasFullDiskAccess {
                Button("Open Full Disk Access Settings…") { model.openPrivacySettings("Privacy_AllFiles") }
            }
            if updater.isAble {
                Divider()
                Toggle("Look for updates once a day", isOn: $updater.checksByItself)
                Text("You have JunkDroid \(updater.running.version). It reads a small public file on GitHub and sends nothing about you.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: 330)
    }

    private func row(_ path: String, removable: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(.secondary)
            Text((path as NSString).abbreviatingWithTildeInPath).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            Spacer()
            if removable {
                Button { model.stopKeeping(path) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless).help("Remove from this list")
            }
        }
    }
}

// MARK: Pages

private struct CachesPage: View {
    var model: AppModel

    var body: some View {
        if model.caches.isEmpty {
            EmptyPage(title: "No caches to clean", detail: "Anything under 1 MB isn't listed.")
        } else {
            let biggest = model.caches.first?.usage.bytes ?? 1
            PageScroll {
                section("Rebuilds by itself", .rebuilds, biggest)
                section("Has to download again", .slow, biggest)
                section("Logs", .log, biggest)
            }
        }
    }

    @ViewBuilder private func section(_ title: String, _ kind: CacheItem.Kind, _ biggest: Int64) -> some View {
        let items = model.caches.filter { $0.kind == kind }
        if !items.isEmpty {
            let free = Set(items.filter { !model.isBusy($0) }.map(\.url))
            SectionHeader(title: title, bytes: items.reduce(0) { $0 + $1.usage.bytes }, all: free, picked: binding(\.pickedCaches))
            ForEach(items) { item in
                let open = model.isOpen(item.owners)
                ItemRow(name: item.name, detail: open ? "Open right now. Quit it to clean this."
                            : item.usedBy.map { "In use by \($0). Close to clean this." } ?? item.detail, usage: item.usage,
                        fraction: Double(item.usage.bytes) / Double(max(1, biggest)), url: item.url, icon: item.app?.url,
                        symbol: item.kind == .log ? "doc.text" : "shippingbox", isOn: binding(\.pickedCaches).contains(item.url), isLocked: model.isBusy(item), model: model) {
                    if open { Button("Quit") { model.quit(item.owners) }.controlSize(.small) }
                }
            }
        }
    }

    private func binding(_ path: ReferenceWritableKeyPath<AppModel, Set<URL>>) -> Binding<Set<URL>> {
        Binding { model[keyPath: path] } set: { model[keyPath: path] = $0 }
    }
}

private struct LeftoversPage: View {
    @Bindable var model: AppModel
    @State private var expanded: Set<String> = []

    var body: some View {
        if model.leftovers.isEmpty {
            EmptyPage(title: "No leftovers", detail: "Every file I checked still has its app.")
        } else {
            let biggest = model.leftovers.first?.bytes ?? 1
            PageScroll {
                section("Probably left behind", .likely, biggest)
                section("Check first", .unsure, biggest)
            }
        }
    }

    @ViewBuilder private func section(_ title: String, _ confidence: Leftover.Confidence, _ biggest: Int64) -> some View {
        let items = model.leftovers.filter { $0.confidence == confidence }
        if !items.isEmpty {
            SectionHeader(title: title, bytes: items.reduce(0) { $0 + $1.bytes },
                          all: confidence == .likely ? Set(items.flatMap(\.files).map(\.url)) : nil, picked: $model.pickedLeftovers)
            ForEach(items) { item in
                let urls = Set(item.files.map(\.url))
                let isExpanded = expanded.contains(item.id)
                ItemRow(name: item.name, detail: item.reason, usage: DiskUsage(bytes: item.bytes, unreadable: item.hasUnreadable),
                        fraction: Double(item.bytes) / Double(max(1, biggest)), url: item.files[0].url, icon: nil, symbol: "app.dashed",
                        isOn: Binding { urls.isSubset(of: model.pickedLeftovers) } set: { on in
                            if on { model.pickedLeftovers.formUnion(urls) } else { model.pickedLeftovers.subtract(urls) }
                        }, model: item.files.count == 1 ? model : nil) {
                    Button {
                        withAnimation(.snappy) { if isExpanded { expanded.remove(item.id) } else { expanded.insert(item.id) } }
                    } label: {
                        HStack(spacing: 3) {
                            Text("\(item.files.count)")
                            Image(systemName: "chevron.right").rotationEffect(.degrees(isExpanded ? 90 : 0))
                        }
                        .font(.system(size: 11)).foregroundStyle(.secondary).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("Show the files")
                    .accessibilityLabel(isExpanded ? "Hide files" : "Show \(item.files.count) files")
                }
                if isExpanded {
                    ForEach(item.files) { file in
                        FileRow(file: file, isOn: $model.pickedLeftovers.contains(file.url), note: nil, model: model)
                    }
                }
            }
        }
    }
}

private struct DockerPage: View {
    var model: AppModel

    var body: some View {
        VStack(spacing: 8) {
            switch model.docker {
            case .ready(let unused, _) where unused > 0:
                Image(systemName: "shippingbox.fill").font(.system(size: 44)).foregroundStyle(Theme.blue.accent)
                Text(unused.fileSize).font(.system(size: 38, weight: .bold)).monospacedDigit().contentTransition(.numericText())
                Text("of unused build cache").font(.system(size: 14, weight: .medium))
                VStack(alignment: .leading, spacing: 7) {
                    Label("Images, containers and volumes stay", systemImage: "checkmark.circle.fill")
                    Label("Your next builds take longer", systemImage: "clock.fill")
                    Label("\(model.engine.rawValue) deletes for good, so there's no undo", systemImage: "exclamationmark.triangle.fill")
                }
                .font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 14)
            case .ready:
                message(.happy, "No unused build cache", "\(model.engine.rawValue) is already tidy.")
            case .notRunning, nil:
                message(.idle, "\(model.engine.rawValue) isn't open", "I can only see its build cache while it's running.")
                if model.isOpeningDocker {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Waiting for \(model.engine.rawValue) to start…") }
                        .font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 8)
                } else if !model.canOpenEngine {
                    Text("Start it with \(Text("colima start").monospaced()) in Terminal.").font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    Button("Open \(model.engine.rawValue)") { model.openDocker() }.controlSize(.large).padding(.top, 8)
                }
            case .failed(let reason, _):
                message(.sorry, "\(model.engine.rawValue) didn't help", reason)
                Button("Try Again") { Task { await model.refreshDocker() } }.controlSize(.large).padding(.top, 8)
            }
        }
        .padding(.horizontal, 40)
        .task { await model.refreshDocker() }
    }

    @ViewBuilder private func message(_ mood: DroidView.Mood, _ title: String, _ detail: String) -> some View {
        DroidView(mood: mood, since: model.phaseSince).frame(height: 110)
        Text(title).font(.system(size: 15, weight: .semibold))
        Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }
}

private struct UninstallPage: View {
    @Bindable var model: AppModel

    var body: some View {
        if let app = model.chosenApp {
            detail(app).transition(.move(edge: .trailing).combined(with: .opacity))
        } else {
            PageScroll {
                Text("Pick an app, or drop one here. Apple's own apps aren't listed.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 8)
                ForEach(model.apps) { app in
                    Button { model.choose(app) } label: {
                        HStack(spacing: 10) {
                            Image(nsImage: Icons.icon(for: app.url)).resizable().frame(width: 26, height: 26)
                            Text(app.name).font(.system(size: 13, weight: .medium))
                            if model.isOpen([app.bundleID]) { Text("Open").font(.system(size: 11)).foregroundStyle(.secondary) }
                            Spacer()
                            if let bytes = model.appSizes[app.url] { SizeText(bytes.fileSize) }
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5).contentShape(.rect)
                    }
                    .buttonStyle(RowButtonStyle())
                }
            }
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    private func note(_ text: String) -> some View {
        Label(text, systemImage: "lock.fill").font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled)
            .padding(.horizontal, 10).padding(.top, 10)
    }

    private func detail(_ app: InstalledApp) -> some View {
        PageScroll {
            HStack(spacing: 12) {
                Button { model.choose(nil) } label: { Image(systemName: "chevron.left").frame(width: 20, height: 28).contentShape(.rect) }
                    .buttonStyle(.plain).help("All apps").accessibilityLabel("All apps")
                Image(nsImage: Icons.icon(for: app.url)).resizable().frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.system(size: 16, weight: .semibold))
                    Text(app.bundleID).font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                if model.isOpen([app.bundleID]) {
                    Button("Quit First") { model.quit([app.bundleID]) }.controlSize(.small)
                } else if let bytes = model.appSizes[app.url] {
                    SizeText(bytes.fileSize)
                }
            }
            .padding(.vertical, 8)
            if let cask = model.homebrewName(of: app) {
                Label("Installed with Homebrew, which will still list it. “brew uninstall --cask \(cask)” removes it from both.", systemImage: "info.circle")
                    .font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled).padding(.bottom, 4)
            }
            if model.isFindingRelated {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Finding its files…").foregroundStyle(.secondary) }
                    .font(.system(size: 12)).padding(.vertical, 12)
            } else if model.related.isEmpty {
                Text("No other files found.").font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 12)
            } else {
                SectionHeader(title: "Its files", bytes: model.related.reduce(0) { $0 + $1.file.usage.bytes },
                              all: Set(model.related.map(\.file.url)), picked: $model.pickedRelated)
                ForEach(model.related) { item in
                    FileRow(file: item.file, isOn: $model.pickedRelated.contains(item.file.url),
                            note: item.file.usage.personal.map { "Holds \($0)" }
                                ?? (item.file.usage.unreadable ? "macOS won't let me look inside" : item.exact ? nil : "Only the name matches"), model: model)
                }
                if model.related.contains(where: { $0.file.place.holdsData || $0.file.usage.personal != nil }) {
                    note("Settings and data aren't ticked for you, in case you want them later.")
                }
            }
            if model.hasOtherCopy {
                note("There's another copy of this app, and it needs the app's files, so they aren't listed.")
            } else if !model.relatedKept.isEmpty {
                note("Staying, because it can't be replaced: " + model.relatedKept.prefix(3).map { ($0.path as NSString).abbreviatingWithTildeInPath }.joined(separator: ", ")
                     + (model.relatedKept.count > 3 ? " and \(model.relatedKept.count - 3) more" : ""))
            }
        }
    }
}

// MARK: Pieces

private struct PageScroll<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) { content }.padding(.horizontal, 16).padding(.bottom, 12)
        }
        .scrollEdgeEffectStyle(.soft, for: .all)
    }
}

private struct SectionHeader: View {
    var title: String
    var bytes: Int64
    /// What "Select all" picks; nil leaves the button out.
    var all: Set<URL>?
    @Binding var picked: Set<URL>
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold))
            Text(bytes.fileSize).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
            Spacer()
            if let all, !all.isEmpty {
                let isAll = all.isSubset(of: picked)
                Button(isAll ? "Select none" : "Select all") {
                    withAnimation(.snappy) { if isAll { picked.subtract(all) } else { picked.formUnion(all) } }
                }
                .buttonStyle(.borderless).font(.system(size: 11)).foregroundStyle(theme.accent)
            }
        }
        .padding(.top, 12).padding(.bottom, 4).padding(.horizontal, 10)
    }
}

private struct ItemRow<Accessory: View>: View {
    var name: String
    var detail: String
    var usage: DiskUsage
    var fraction: Double
    var url: URL
    var icon: URL?
    var symbol: String
    @Binding var isOn: Bool
    /// Can't be picked right now, because its app is open.
    var isLocked = false
    /// Set when the row stands for one file, which can then be kept from its menu.
    var model: AppModel?
    @ViewBuilder var accessory: Accessory

    @State private var hovering = false
    @State private var grown = false
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            Toggle(name, isOn: $isOn.animation(.snappy)).toggleStyle(.checkbox).labelsHidden().disabled(isLocked)
            Group {
                if let icon {
                    Image(nsImage: Icons.icon(for: icon)).resizable()
                } else {
                    Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(theme.accent)
                }
            }
            .frame(width: 26, height: 26)
            .scaleEffect(isOn ? 1.08 : 1)
            .rotationEffect(.degrees(isOn ? -5 : 0))
            .animation(.spring(duration: 0.35, bounce: 0.55), value: isOn)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(detail)
            }
            Spacer(minLength: 8)
            accessory
            SizeText(usage.unreadable ? "Size unknown" : usage.bytes.fileSize)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(alignment: .leading) {
            // Longer bar, bigger item.
            GeometryReader { proxy in
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(theme.accent.opacity(isOn ? 0.26 : hovering ? 0.16 : 0.1))
                    .frame(width: grown ? max(18, proxy.size.width * fraction) : 0)
            }
        }
        .contentShape(.rect)
        .onTapGesture { if !isLocked { withAnimation(.snappy) { isOn.toggle() } } }
        .onHover { hovering = $0 }
        .onAppear { withAnimation(.spring(duration: 0.7, bounce: 0.15)) { grown = true } }
        .contextMenu { FileMenu(url: url, model: model) }
    }
}

private struct FileRow: View {
    var file: FoundFile
    @Binding var isOn: Bool
    var note: String?
    var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Toggle(file.url.lastPathComponent, isOn: $isOn.animation(.snappy)).toggleStyle(.checkbox).labelsHidden()
            Image(systemName: file.place.symbol).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 16)
            Text(file.url.lastPathComponent).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            Text(note.map { "\(file.place.label). \($0)." } ?? file.place.label).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).layoutPriority(-1)
            Spacer(minLength: 8)
            SizeText(file.usage.unreadable ? "Size unknown" : file.usage.bytes.fileSize)
        }
        .padding(.leading, 30).padding(.trailing, 10).padding(.vertical, 3)
        .contentShape(.rect)
        .onTapGesture { withAnimation(.snappy) { isOn.toggle() } }
        .contextMenu { FileMenu(url: file.url, model: model) }
        .help(file.url.path)
    }
}

private struct FileMenu: View {
    var url: URL
    var model: AppModel?
    var body: some View {
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        if let model { Button("Never Touch This") { model.keep(url) } }
    }
}

private struct SizeText: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary).fixedSize() }
}

private struct RowButtonStyle: ButtonStyle {
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.12 : hovering ? 0.06 : 0), in: .rect(cornerRadius: 9, style: .continuous))
            .onHover { hovering = $0 }
    }
}

private struct EmptyPage: View {
    var title: String
    var detail: String
    var body: some View {
        VStack(spacing: 6) {
            DroidView(mood: .happy).frame(height: 110)
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

extension Binding where Value == Set<URL> {
    func contains(_ url: URL) -> Binding<Bool> {
        Binding<Bool> { wrappedValue.contains(url) } set: { on in
            if on { wrappedValue.insert(url) } else { wrappedValue.remove(url) }
        }
    }
}
