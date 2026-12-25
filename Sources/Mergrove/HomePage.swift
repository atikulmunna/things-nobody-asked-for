import SwiftUI

struct HomePage: View {
    @Environment(Store.self) private var store
    @State private var reorder = Reorder()
    @State private var wide = false
    @State private var deeds: [Deed] = []
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if store.pinned.isEmpty {
                    HStack(spacing: 12) {
                        Text("Pin the repositories you open most and they show up here.").foregroundStyle(Palette.lichen)
                        Button("Choose repositories") { store.show(.repos) }.buttonStyle(Solid(primary: true))
                    }
                    .font(.body13)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Pinned").font(.heading).foregroundStyle(Palette.mist)
                            Spacer()
                            if store.editingPins {
                                Button("Done") { store.stopEditingPins() }.buttonStyle(Solid(primary: true)).keyboardShortcut(.defaultAction)
                                    .background { Button("Done") { store.stopEditingPins() }.keyboardShortcut(.cancelAction).hidden().accessibilityHidden(true) }
                            } else {
                                Button("Edit") { store.editPins() }.buttonStyle(Solid()).help("Rearrange or unpin")
                            }
                        }
                        .padding(.leading, 12)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 235, maximum: 380), spacing: 8)], spacing: 6) {
                            ForEach(Array(store.cards.enumerated()), id: \.element.id) { i, repo in
                                PinTile(repo: repo, reorder: reorder, place: i).modifier(Movable(id: repo.id, index: i, reorder: reorder))
                            }
                            if store.editingPins {
                                Button { store.show(.repos) } label: {
                                    HStack(spacing: 9) { Image(systemName: "plus").font(.system(size: 13, weight: .medium)); Text("Add a repository").font(.strong13) }
                                        .foregroundStyle(Palette.lichen).frame(maxWidth: .infinity).frame(height: 52)
                                        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.track, lineWidth: 1) }
                                        .contentShape(.rect(cornerRadius: 10))
                                }
                                .buttonStyle(Press()).transition(.opacity)
                            }
                        }
                        .coordinateSpace(.named("pins"))
                        .focusable(store.editingPins).focused($focused).focusEffectDisabled()
                        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                            guard store.editingPins else { return .ignored }
                            step(press.key, moving: press.modifiers.contains(.option)); return .handled
                        }
                        .onChange(of: store.editingPins, initial: true) { focused = store.editingPins }
                    }
                }
                Line()
                let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 37)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
                layout { work; if !wide { Line() }; unread }.overlay { if wide { Line(vertical: true).padding(.vertical, -24) } }
                Loaded("year", every: { _ in 1800 }, quiet: true) { try await store.github().year() } content: { year in
                    // Not before what is above it, which would push it down.
                    if year.total > 0, settled { VStack(alignment: .leading, spacing: 24) { Line(); YearView(year: year) } }
                }
            }
            .onGeometryChange(for: Bool.self) { $0.size.width > 880 } action: { wide = $0 }
            .background {
                // Asked for at once, although its place depends on how long the lists are.
                Loaded("activity", every: { _ in 300 }, quiet: true) { try await store.github().activity(of: store.account.name ?? "") } content: { found in
                    Color.clear.onChange(of: found, initial: true) { withAnimation(.smooth(duration: 0.25)) { deeds = found } }
                }
            }
            .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 30)
            .frame(maxWidth: 1240).frame(maxWidth: .infinity)
        }
    }

    /// Arrow keys choose a pin while editing; with Option held they move it.
    private func step(_ key: KeyEquivalent, moving: Bool) {
        guard let now = store.chosenPlace, let first = reorder.slots[0] else { return }
        let columns = max(1, store.pinned.indices.count { reorder.slots[$0]?.minY == first.minY })
        let next = now + (key == .leftArrow ? -1 : key == .rightArrow ? 1 : key == .upArrow ? -columns : columns)
        guard store.pinned.indices.contains(next) else { return }
        if moving { withAnimation(.snappy(duration: 0.24)) { store.choosePin(store.pinned[now]); store.movePin(store.pinned[now], to: next) } }
        else { store.choosePin(store.pinned[next]) }
    }

    private var work: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !store.waiting.items.isEmpty { section("Waiting on you") { rows(store.waiting, \.waiting) }; Line() }
            section("Your pull requests") {
                if store.mine.items.isEmpty { note(store.listsLoaded ? "None open" : "Loading") } else { rows(store.mine, \.mine) }
            }
            if settled, wide, spare <= 0 { activity(rows: min(5, max(3, -spare))) }
            // With nothing of yours open, the places you were last are the likeliest next stop.
            if showsRecent {
                Line()
                section("Recently pushed") { ForEach(store.recent) { RepoRow(repo: $0, amongOthers: true) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func rows(_ list: Listing<ThreadSummary>, _ size: WritableKeyPath<HomeSize, Int>) -> some View {
        ForEach(list.items) { ThreadRow(thread: $0) }
        if list.hasMore {
            if store.homeLoaded[keyPath: size] < HomeSize.most {
                MoreRow(list: list, loading: store.homeSize[keyPath: size] != store.homeLoaded[keyPath: size]) { store.showMore(size) }
            } else { note("Showing \(list.count) of \((list.total ?? list.count).formatted())") }
        }
    }

    /// Whether the lists are as long as they will be. "Recently pushed" can still come when nothing of yours is open.
    private var settled: Bool { store.listsLoaded && (store.reposLoaded || !store.mine.items.isEmpty) }
    private var showsRecent: Bool { store.listsLoaded && store.mine.items.isEmpty && !store.recent.isEmpty }
    /// How many rows longer your work is than the unread ones beside it. What you did lately goes below the shorter of the two,
    /// and last when everything is in one column.
    private var spare: Int { store.waiting.count + store.mine.count + (showsRecent ? store.recent.count : 0) - min(store.unread.count, 6) }
    @ViewBuilder private func activity(rows: Int) -> some View {
        if !deeds.isEmpty { VStack(alignment: .leading, spacing: 20) { Line(); section("Latest activity") { ForEach(deeds.prefix(rows)) { DeedRow(deed: $0) } } } }
    }

    private var unread: some View {
        VStack(alignment: .leading, spacing: 20) {
            unreadOnes
            if settled, !wide || spare > 0 { activity(rows: wide ? min(8, max(3, spare + 1)) : 5) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private var unreadOnes: some View {
        section("Unread") {
            if store.unread.isEmpty { note(store.listsLoaded ? "All caught up" : "Loading") }
            let unread = store.unread
            ForEach(unread.prefix(6)) { item in
                Row(height: 52) { store.show(.inbox); store.read(item) } content: {
                    InboxGlyph(item: item)
                    InboxLines(item: item, detail: item.repo.repoName)
                    Spacer(minLength: 8)
                    Text(Format.ago(item.date)).font(.small).foregroundStyle(Palette.lichen)
                }
            }
            if unread.count > 6 { EndRow(title: "Show all", shown: "6 of \(unread.count)\(store.inboxIsFull ? "+" : "")", symbol: "chevron.right") { store.show(.inbox) } }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.heading).foregroundStyle(Palette.mist).padding(.leading, 12).padding(.bottom, 5)
            content()
        }
    }
    private func note(_ text: String) -> some View { Text(text).font(.body13).foregroundStyle(Palette.lichen).padding(.leading, 12).padding(.top, 4) }
}

/// A pinned repository: its name, and how its latest run is doing. The ring sits right above the icons of the lists below.
struct PinTile: View {
    @Environment(Store.self) private var store
    @State private var hovering = false
    let repo: Repo, reorder: Reorder, place: Int

    var body: some View {
        let phase = repo.run?.phase, editing = store.editingPins, held = reorder.id == repo.id || store.chosenPlace == place
        Button { if !reorder.swallowsClick { if editing { store.choosePin(repo.id) } else { store.open(.repo(repo.id)) } } } label: {
            HStack(spacing: 10) {
                Ring(repo.run?.arcs ?? [], size: 18)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Text(store.cardTitle(repo)).font(.strong13).foregroundStyle(Palette.mist).lineLimit(1).truncationMode(.middle)
                            RepoMarks(repo: repo)
                        }
                        if !editing { Stars(repo: repo) }
                        if repo.pullRequests > 0, !editing {
                            HStack(spacing: 3) { PullRequestGlyph().scaleEffect(0.85); Text(repo.pullRequests, format: .number.notation(.compactName)).monospacedDigit() }
                                .fixedSize().accessibilityElement().accessibilityLabel("\(repo.pullRequests) open pull requests")
                        }
                    }
                    // Only running ones need a clock.
                    TimelineView(.periodic(from: .now, by: phase == .running ? 1 : 30)) { time in
                        let line = status(time.date)
                        Text(line).monospacedDigit().lineLimit(1).contentTransition(.numericText()).animation(.smooth, value: line)
                            .foregroundStyle(phase == .failed ? Palette.red : phase == .running ? Palette.blue : Palette.lichen)
                    }
                }
                Spacer(minLength: 0)
            }
            .font(.small).foregroundStyle(Palette.lichen)
            .padding(.leading, 12).padding(.trailing, editing ? 40 : 12).frame(height: 52)
            // While you arrange them they are pieces to pick up. Otherwise there is nothing around them.
            .background(held ? Palette.raised : editing || hovering ? Palette.surface : .clear, in: .rect(cornerRadius: 10))
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(Press())
        .overlay(alignment: .trailing) {
            if editing {
                // Letting go of a dragged one on this button isn't a click on it.
                Button { if !reorder.swallowsClick { withAnimation(.smooth(duration: 0.28)) { store.togglePin(repo.id) } } } label: {
                    Image(systemName: "xmark").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Palette.mist)
                        .frame(width: 22, height: 22).background(Palette.track, in: .circle)
                        .modifier(Jiggle(place: place)).padding(11).contentShape(.circle)
                }
                .buttonStyle(Press()).help("Unpin").accessibilityLabel("Unpin \(repo.name)").transition(.opacity)
            }
        }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .contextMenu {
            if let run = repo.run, run.phase == .failed, repo.canWrite {
                Button("Run Failed Jobs Again") { Task { if let problem = await store.rerun(repo.id, run.id) { store.say(problem, passed: false) } } }
            }
            if let run = repo.run { Button("Show Latest Run") { store.open(.run(repo.id, run.id)) } }
            Button("Show Pull Requests") { store.open(.repo(repo.id, .pulls)) }
            Divider()
            Button("Edit Pins") { store.editPins(repo.id) }
            Button("Unpin") { store.togglePin(repo.id) }
        }
    }

    private func status(_ now: Date) -> String {
        guard let run = repo.run else {
            return !repo.checked ? "Checking" : repo.pushed.map { "Pushed \(Format.ago($0, from: now))" } ?? "No activity"
        }
        switch run.phase {
        case .running: return [Format.remaining(run, at: now), run.count].compactMap(\.self).joined(separator: ", ")
        case .waiting: return "Queued"
        default: return "\(run.phase.spoken) \(Format.ago(run.finished ?? run.started, from: now))"
        }
    }
}
