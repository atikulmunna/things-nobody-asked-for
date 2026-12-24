import SwiftUI

struct HomePage: View {
    @Environment(Store.self) private var store
    @State private var reorder = Reorder()
    @State private var wide = false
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
                layout { work; if !wide { Line() }; unread }.overlay { if wide { Line(vertical: true).padding(.top, -24) } }
            }
            .onGeometryChange(for: Bool.self) { $0.size.width > 880 } action: { wide = $0 }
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
            // With nothing of yours open, the places you were last are the likeliest next stop.
            if store.listsLoaded, store.mine.items.isEmpty, !store.recent.isEmpty {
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

    private var unread: some View {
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
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.heading).foregroundStyle(Palette.mist).padding(.leading, 12).padding(.bottom, 5)
            content()
        }
    }
    private func note(_ text: String) -> some View { Text(text).font(.body13).foregroundStyle(Palette.lichen).padding(.leading, 12).padding(.top, 4) }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
    func trimmingSuffix(_ end: String) -> String { hasSuffix(end) ? String(dropLast(end.count)) : self }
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
                            if repo.isPrivate { Image(systemName: "lock.fill").font(.system(size: 8.5)).accessibilityLabel("Private") }
                        }
                        if repo.pullRequests > 0, !editing {
                            HStack(spacing: 3) { PullRequestGlyph().scaleEffect(0.85); Text(repo.pullRequests, format: .number.notation(.compactName)).monospacedDigit() }
                                .fixedSize().accessibilityElement().accessibilityLabel("\(repo.pullRequests) open pull requests")
                        }
                    }
                    // Only running ones need a clock.
                    TimelineView(.periodic(from: .now, by: phase == .running ? 1 : 30)) { time in
                        let line = status(time.date)
                        Text(line).monospacedDigit().lineLimit(1).contentTransition(.numericText()).animation(.smooth, value: line)
                            .foregroundStyle(phase == .failed ? Palette.red : phase == .running ? Palette.aqua : Palette.lichen)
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

/// Gives a little under the pointer, so a press feels like one.
struct Press: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1).animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

/// Buttons inside pages. Glass is for what floats above them: the toolbar, the comment box and notices.
struct Solid: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.strong13).lineLimit(1).fixedSize().foregroundStyle(primary ? Palette.onDeep : Palette.mist)
            .padding(.horizontal, 14).frame(height: 28)
            .background(primary ? Palette.deep : Palette.raised, in: .capsule).contentShape(.capsule)
            .brightness(configuration.isPressed ? -0.06 : hovering && enabled ? 0.07 : 0).opacity(enabled ? 1 : 0.45)
            .onHover { hovering = $0 }.animation(.easeOut(duration: 0.12), value: hovering)
    }
}

struct KindGlyph: View {
    let isPullRequest: Bool
    /// Notifications don't say how things stand, so those stay grey.
    var state: ThreadState?
    var body: some View {
        Group { if state == .merged { MergeGlyph() } else if isPullRequest { PullRequestGlyph() } else { Image(systemName: "smallcircle.filled.circle").accessibilityHidden(true) } }
            .foregroundStyle(state?.color(isPullRequest: isPullRequest) ?? Palette.lichen).frame(width: 18)
    }
}

/// What a notification is about.
struct InboxGlyph: View {
    let item: InboxItem
    var body: some View {
        switch item.target {
        case .release: Image(systemName: "tag").foregroundStyle(Palette.lichen).frame(width: 18).accessibilityHidden(true)
        case .repo(_, .runs, _): Image(systemName: TabIcon.runs.symbol).foregroundStyle(Palette.lichen).frame(width: 18).accessibilityHidden(true)
        default: KindGlyph(isPullRequest: item.isPullRequest)
        }
    }
}

/// A notification's title and why you got it, which stands out when it is up to you.
struct InboxLines: View {
    let item: InboxItem, detail: String
    var dimmed = false
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.title).font(.body13).foregroundStyle(dimmed ? Palette.lichen : Palette.mist)
            HStack(spacing: 8) {
                Text(item.reason).foregroundStyle(item.isUpToYou ? Palette.amber : Palette.lichen).layoutPriority(1)
                Text(detail).foregroundStyle(Palette.lichen)
            }
            .font(.small)
        }
        .lineLimit(1)
    }
}

struct TwoLines: View {
    let title: String, detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.body13).foregroundStyle(Palette.mist).lineLimit(1)
            Text(detail).font(.small).foregroundStyle(Palette.lichen).lineLimit(1)
        }
    }
}

/// An issue or pull request in a list, with a ring for its checks.
struct ThreadRow: View {
    @Environment(Store.self) private var store
    let thread: ThreadSummary
    var inRepo = false

    var body: some View {
        Row(height: 52) { store.open(.thread(thread.repo, thread.number)) } content: {
            KindGlyph(isPullRequest: thread.isPullRequest, state: thread.state)
            VStack(alignment: .leading, spacing: 3) {
                Text(thread.title).font(.body13).foregroundStyle(Palette.mist).lineLimit(1)
                HStack(spacing: 10) {
                    Text(detail).lineLimit(1).layoutPriority(1)
                    if thread.isPullRequest {
                        DiffCount(added: thread.additions, removed: thread.deletions).fixedSize()
                        if thread.state == .open { review.lineLimit(1) }
                    }
                }
                .font(.small).foregroundStyle(Palette.lichen)
                if !thread.tags.isEmpty { Flow(spacing: 5) { ForEach(thread.tags, id: \.self) { TagView(tag: $0) } }.padding(.top, 3) }
            }
            .padding(.vertical, 8)
            Spacer(minLength: 8)
            if thread.comments > 0 {
                Label("\(thread.comments)", systemImage: "bubble.left").labelStyle(.titleAndIcon).font(.small).foregroundStyle(Palette.lichen)
                    .accessibilityLabel("\(thread.comments) comments")
            }
            if let checks = thread.checks { Ring(checks, size: 14) }
        }
    }
    private var detail: String {
        let place = inRepo ? "#\(thread.number) by \(thread.author?.login ?? "someone")" : "\(thread.repo.repoName) #\(thread.number)"
        return "\(place), \(thread.state == .open ? "" : thread.state.word.lowercased() + ", ")opened \(Format.ago(thread.opened))"
    }
    private var review: Text {
        switch thread.review {
        case .approved: Text("Approved").foregroundStyle(Palette.green)
        case .changesRequested: Text("Changes requested").foregroundStyle(Palette.red)
        case .needed: Text("Needs a review").foregroundStyle(Palette.amber)
        case .none: Text("No review yet")
        }
    }
}

extension ThreadState {
    /// A closed issue is done with. A closed pull request was turned down.
    func color(isPullRequest: Bool) -> Color {
        switch self { case .open: Palette.green; case .merged: Palette.merged; case .draft: Palette.lichen; case .closed: isPullRequest ? Palette.red : Palette.lichen }
    }
}
