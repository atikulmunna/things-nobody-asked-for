import SwiftUI

@main
struct MergroveApp: App {
    @State private var store: Store

    init() {
        let store = Store()
        _store = State(initialValue: store)
        AlertCenter.shared.listen { repo, run in
            NSApplication.shared.activate()
            NSApplication.shared.windows.first { $0.isMiniaturized }?.deminiaturize(nil)
            store.openRun(run, of: repo)
        }
    }

    var body: some Scene {
        Window("Mergrove", id: "main") {
            MainView().environment(store).task(id: store.account.session) { await store.start() }
                .frame(minWidth: 860, minHeight: 520)
                .preferredColorScheme(.dark)
                .tint(Palette.blue)
                .task { await store.checkAlerts() }
                .task { await store.keepUpdated() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await store.checkAlerts() } }
        }
        .defaultSize(width: 1180, height: 720)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(store.updater.found.map { "Update to Mergrove \($0.version)…" } ?? "Check for Updates…") {
                    NSApplication.shared.windows.first { $0.isMiniaturized }?.deminiaturize(nil)
                    Task { await store.updater.ask() }
                }
                .disabled(store.demo || !store.updater.isAble || store.updater.state != .idle)
            }
            CommandGroup(after: .appSettings) {
                Toggle("Tell Me When Runs Finish", isOn: Binding(get: { store.alerts.on }, set: { on in Task { await store.tellMe(on) } })).disabled(store.demo)
                Toggle("Check for Updates Automatically", isOn: Bindable(store.updater).byItself).disabled(store.demo || !store.updater.isAble)
                Button(store.account.name.map { "Sign Out of \($0)…" } ?? "Sign Out…") { store.asksToSignOut = true }.disabled(!store.ready || store.demo)
            }
            CommandGroup(before: .sidebar) {
                ForEach(Array(Page.allCases.enumerated()), id: \.element) { i, page in
                    Button(page.rawValue) { store.show(page) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
                }
                Button("Back") { store.back() }.keyboardShortcut("[").disabled(store.path.isEmpty)
                Button(store.editingPins ? "Stop Editing Pins" : "Edit Pins") { if store.editingPins { store.stopEditingPins() } else { store.editPins() } }
                    .keyboardShortcut("e").disabled(store.pinned.isEmpty)
                Button("Refresh") { store.refresh() }.keyboardShortcut("r")
                Divider()
                Button("Bigger Code") { store.zoom(1) }.keyboardShortcut("+").disabled(store.codeSize == CodeSize.all.last)
                Button("Smaller Code") { store.zoom(-1) }.keyboardShortcut("-").disabled(store.codeSize == CodeSize.all.first)
                Button("Normal Code Size") { store.zoom(0) }.keyboardShortcut("0").disabled(store.codeSize == CodeSize.normal)
                Divider()
            }
            TextEditingCommands()
        }
    }
}

struct RouteView: View {
    let route: Route
    var body: some View {
        switch route {
        case .repo(let id, let tab, let ref): RepoPage(id: id, tab: tab, ref: ref)
        case .thread(let repo, let number, let part): ThreadPage(repo: repo, number: number, part: part)
        case .run(let repo, let id): RunPage(repo: repo, id: id)
        case .commit(let repo, let sha): CommitPage(repo: repo, sha: sha)
        case .release(let repo, let id): ReleasePage(repo: repo, id: id)
        case .contributor(let repo, let login): ContributorPage(repo: repo, login: login)
        case .file(let repo, let path, let ref): FilePage(repo: repo, path: path, ref: ref)
        }
    }
}

struct MainView: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fullScreen = false

    /// What "Open on GitHub" refers to: the front page, or the item in the inbox's reader.
    private var current: Route? {
        store.path.last ?? (store.page == .inbox ? store.inbox.first { $0.id == store.selected }?.target : nil)
    }
    private func title(_ page: Page) -> String {
        let count = store.unread.count
        return page != .inbox || count == 0 ? page.rawValue : "Inbox \(count)\(store.inboxIsFull ? "+" : "")"
    }

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Group {
                if store.ready, store.account.signingIn == nil { pages }
                else if store.ready || store.account.needsSignIn { WelcomePage() }
                else if let problem = store.problem {
                    ContentUnavailableView("Not connected", systemImage: "link", description: Text(problem.message)).textSelection(.enabled)
                } else { ProgressView().controlSize(.small) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.base)
            .overlayPreferenceValue(BottomBar.self, alignment: .bottom) { Notices(above: $0) }
            .toolbar {
                if !store.path.isEmpty {
                    ToolbarItem(placement: .navigation) {
                        Button("Back", systemImage: "chevron.left") { store.back() }.help("Back")
                    }
                }
                if store.account.signingIn == nil, store.ready || !store.account.needsSignIn {
                    ToolbarItem(placement: .principal) {
                        Picker("Page", selection: Binding(get: { store.page }, set: { store.show($0) })) {
                            ForEach(Page.allCases, id: \.self) { Text(title($0)).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                }
                if store.ready, let current {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Open on GitHub", systemImage: "arrow.up.forward") { NSWorkspace.shared.open(current.web) }.help("Open on GitHub")
                    }
                }
            }
            .toolbar(removing: .title)
            // In full screen macOS puts the toolbar on a grey bar of its own, unless it is given a color.
            .toolbarBackground(Palette.base, for: .windowToolbar)
            .toolbarBackgroundVisibility(fullScreen ? .visible : .hidden, for: .windowToolbar)
        }
        .containerBackground(Palette.base, for: .window)
        .environment(\.codeSize, store.codeSize)
        // Where + needs the Shift key, ⌘= is what people press. A menu item can have only one shortcut.
        .background { Button("Bigger Code") { store.zoom(1) }.keyboardShortcut("=").hidden().accessibilityHidden(true) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { _ in fullScreen = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in fullScreen = false }
        .confirmationDialog("Sign out of GitHub?", isPresented: $store.asksToSignOut, titleVisibility: .visible) {
            Button("Sign Out") { store.signOut() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(store.account.access == .own ? "Mergrove forgets your login. To take away its access as well, remove Mergrove under Applications in your GitHub settings."
                 : "Mergrove stops using the login of GitHub's command line tool. The tool itself stays signed in.")
        }
        .modifier(UpdateQuestion())
        // Links to things the app can show open here; the rest go to the browser.
        .environment(\.openURL, OpenURLAction { url in
            if let route = Route(link: url) { store.open(route); return .handled }
            return ["https", "http", "mailto"].contains(url.scheme ?? "") ? .systemAction : .discarded
        })
    }

    /// Pages under the front one stay alive, so going back finds them as they were.
    private var pages: some View {
        @Bindable var store = store
        return ZStack {
            Group {
                switch store.page {
                case .home: HomePage()
                case .inbox: if store.path.isEmpty { InboxPage().searchable(text: $store.search, prompt: "Search inbox") } else { InboxPage() }
                case .repos, .shared:
                    let list = ReposPage(shared: store.page == .shared)
                    if store.path.isEmpty { list.searchable(text: $store.search, prompt: "Find a repository") } else { list }
                }
            }
            .transition(.opacity)
            .environment(\.isCovered, !store.path.isEmpty)
            .allowsHitTesting(store.path.isEmpty).accessibilityHidden(!store.path.isEmpty)
            .transformPreference(BottomBar.self) { if !store.path.isEmpty { $0 = 0 } }
            ForEach(Array(store.path.enumerated()), id: \.offset) { i, route in
                RouteView(route: route).frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.base)
                    .environment(\.isCovered, i != store.path.count - 1)
                    .allowsHitTesting(i == store.path.count - 1).accessibilityHidden(i != store.path.count - 1)
                    .transformPreference(BottomBar.self) { if i != store.path.count - 1 { $0 = 0 } }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: 18)))
            }
        }
    }
}

/// Asks before Mergrove quits to make room for a new version.
struct UpdateQuestion: ViewModifier {
    @Environment(Store.self) private var store
    func body(content: Content) -> some View {
        let updater = store.updater
        content.confirmationDialog("Mergrove \(updater.found?.version ?? "") is available", isPresented: Bindable(updater).asks, titleVisibility: .visible) {
            Button("Install and Reopen") { Task { await updater.install() } }
            Button("What's New") { if let update = updater.found { Task { await store.showNews(of: update) } } }
            Button("Later", role: .cancel) {}
        } message: { Text(message) }
    }
    private var message: String {
        let isWriting = store.drafts.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return ["You have \(store.updater.running.version). \(store.updater.found?.notes ?? "")",
                "Mergrove quits and reopens by itself." + (isWriting ? " Post the comment you're writing first, or it's gone." : ""),
                store.account.access == .own ? "macOS may ask about your saved login. Choose Always Allow." : ""].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

/// One line of glass at the bottom: news, or why the data is getting old.
private struct Notices: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The height of a comment box to stay clear of.
    let above: CGFloat

    var body: some View {
        ZStack {
            if let progress = store.updater.progress {
                HStack(spacing: 9) {
                    Ring([Arc(phase: .running, progress: max(progress.share, 0.03))], size: 15)
                    pill(progress.text)
                }
                .modifier(Glass()).transition(.opacity)
            } else if let notice = store.notice {
                Button { if let route = notice.route { store.open(route) } else if notice.opensSettings { store.alerts.openSettings() } else if notice.offersUpdate { store.updater.asks = true }; store.notice = nil } label: {
                    HStack(spacing: 9) {
                        if notice.offersUpdate { Image(systemName: "arrow.down.circle").font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.blue) }
                        else { Ring(notice.waits ? .waiting : notice.passed ? .passed : .failed, size: 15) }
                        pill(notice.text)
                    }
                    .modifier(Glass())
                }
                .buttonStyle(.plain)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            } else if store.ready, let problem = store.problem {
                pill("\(problem.message.trimmingSuffix(".")). Showing the last update.").modifier(Glass()).transition(.opacity)
            }
        }
        .padding(.bottom, max(20, above + 4))
        .animation(.smooth, value: store.notice)
    }
    private func pill(_ text: String) -> some View { Text(text).font(.strong13).foregroundStyle(Palette.mist) }

    private struct Glass: ViewModifier {
        func body(content: Content) -> some View {
            content.padding(.horizontal, 18).padding(.vertical, 11).contentShape(.capsule)
                .glassEffect(.regular.tint(Palette.raised.opacity(0.6)).interactive(), in: .capsule)
        }
    }
}
