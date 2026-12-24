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
                                Button("Edit") { store.editPins() }.buttonStyle(Solid()).help("Rearrange pins and give them colors")
                            }
                        }
                        .padding(.leading, 12)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 235, maximum: 380), spacing: 10, alignment: .top)], spacing: 10) {
                            let open = reorder.id == nil ? store.chosenPlace : reorder.openPlace
                            ForEach(Array(store.cards.enumerated()), id: \.element.id) { i, repo in
                                VStack(spacing: 0) {
                                    RepoCard(repo: repo, reorder: reorder, place: i)
                                        .modifier(Movable(id: repo.id, index: i, reorder: reorder))
                                    if i == open { ColorDots(id: repo.id).opacity(reorder.id == nil ? 1 : 0).transition(.opacity) }
                                }
                                .zIndex(reorder.id == repo.id ? 1 : 0)
                            }
                            if store.editingPins {
                                Button { store.show(.repos) } label: {
                                    HStack(spacing: 9) { Image(systemName: "plus").font(.system(size: 13, weight: .medium)); Text("Add a repository").font(.strong13) }
                                        .foregroundStyle(Palette.lichen).frame(maxWidth: .infinity).frame(height: 72)
                                        .overlay { RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(Palette.rule, lineWidth: 1) }
                                        .contentShape(.rect(cornerRadius: 17))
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
                Line(light: 0.5)
                let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 37)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
                layout { work; if !wide { Line() }; unread }.overlay { if wide { Line(vertical: true, light: 0).padding(.top, -24) } }
            }
            .onGeometryChange(for: Bool.self) { $0.size.width > 880 } action: { wide = $0 }
            .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 30)
            .frame(maxWidth: 1240).frame(maxWidth: .infinity)
        }
    }

    /// Arrow keys choose a card while editing; with Option held they move it.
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
            if !store.waiting.isEmpty { section("Waiting on you") { ForEach(store.waiting) { ThreadRow(thread: $0) } }; Line() }
            section("Your pull requests") {
                if store.mine.isEmpty { note(store.listsLoaded ? "None open" : "Loading") } else { ForEach(store.mine) { ThreadRow(thread: $0) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var unread: some View {
        section("Unread") {
            if store.unread.isEmpty { note(store.listsLoaded ? "All caught up" : "Loading") }
            ForEach(store.unread.prefix(6)) { item in
                Row(height: 52) { store.show(.inbox); store.read(item) } content: {
                    KindGlyph(isPullRequest: item.isPullRequest)
                    TwoLines(title: item.title, detail: "\(item.repo.repoName), \(item.reason.lowercasedFirst)", dimmed: false)
                    Spacer(minLength: 8)
                    Text(Format.ago(item.date)).font(.small).foregroundStyle(Palette.lichen)
                }
            }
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
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

struct RepoCard: View {
    @Environment(Store.self) private var store
    @State private var hovering = false
    let repo: Repo, reorder: Reorder, place: Int

    var body: some View {
        let running = repo.run?.phase == .running, failed = repo.run?.phase == .failed
        let color = store.badge(repo.id) ?? .phthalo
        Button { if !reorder.swallowsClick { if store.editingPins { store.choosePin(repo.id) } else { store.open(.repo(repo.id)) } } } label: {
            HStack(spacing: 13) {
                Ring(repo.run?.arcs ?? [], size: 34, ink: color.ink)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(store.cardTitle(repo)).font(.system(size: 14.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        if repo.isPrivate {
                            Image(systemName: "lock.fill").font(.system(size: 8.5)).opacity(0.8).accessibilityLabel("Private")
                        }
                        Spacer(minLength: 6)
                        if repo.pullRequests > 0, !store.editingPins {
                            HStack(spacing: 4) { PullRequestGlyph(); Text(repo.pullRequests, format: .number.notation(.compactName)).monospacedDigit() }
                                .font(.small).fixedSize()
                                .accessibilityElement().accessibilityLabel("\(repo.pullRequests) open pull requests")
                        }
                    }
                    // Only running cards need a clock.
                    TimelineView(.periodic(from: .now, by: running ? 1 : 30)) { time in
                        let line = status(time.date)
                        Text(line).font(.system(size: 12, weight: failed ? .medium : .regular)).monospacedDigit().lineLimit(1)
                            .contentTransition(.numericText()).animation(.smooth, value: line)
                            .foregroundStyle(failed ? Palette.alarm : color.ink)
                            // The pill reaches outside the text, so the line sits where it does on every other card.
                            .background { if failed { Capsule().fill(.white).padding(.horizontal, -7).padding(.vertical, -2) } }
                            .padding(.leading, failed ? 7 : 0)
                    }
                }
            }
            .padding(.trailing, store.editingPins ? 30 : 0)
            .foregroundStyle(color.ink).padding(.horizontal, 15).frame(height: 72)
            .background(color.fill, in: .rect(cornerRadius: 17, style: .continuous))
            .brightness(hovering ? 0.05 : 0)
            .contentShape(.rect(cornerRadius: 17))
        }
        .buttonStyle(Press())
        .overlay(alignment: .trailing) {
            if store.editingPins {
                // Letting go of a dragged card on this button isn't a click on it.
                Button { if !reorder.swallowsClick { withAnimation(.smooth(duration: 0.28)) { store.togglePin(repo.id) } } } label: {
                    Image(systemName: "xmark").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(color.ink)
                        .frame(width: 22, height: 22).background(color.ink.opacity(0.16), in: .circle)
                        .modifier(Jiggle(place: place)).padding(11).contentShape(.circle)
                }
                .buttonStyle(Press()).help("Unpin").accessibilityLabel("Unpin \(repo.name)").transition(.opacity)
            }
        }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .contextMenu {
            if let run = repo.run, run.phase == .failed, repo.canWrite {
                Button("Run Failed Jobs Again") { Task { if let problem = await store.rerun(repo.id, run.id) { store.say(problem, passed: false) } } }
            }
            if let run = repo.run { Button("Show Latest Run") { store.open(.run(repo.id, run.id)) } }
            Button("Show Pull Requests") { store.open(.repo(repo.id, .pulls)) }
            Divider()
            ColorPalette(id: repo.id)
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
        configuration.label.font(.strong13).lineLimit(1).fixedSize().foregroundStyle(primary ? .white : Palette.mist)
            .padding(.horizontal, 14).frame(height: 28)
            .background(primary ? PinColor.phthalo.color : Palette.line, in: .capsule).contentShape(.capsule)
            .brightness(configuration.isPressed ? -0.06 : hovering && enabled ? 0.07 : 0).opacity(enabled ? 1 : 0.45)
            .onHover { hovering = $0 }.animation(.easeOut(duration: 0.12), value: hovering)
    }
}

struct KindGlyph: View {
    let isPullRequest: Bool
    var color = Palette.lichen
    var body: some View {
        Group { if isPullRequest { PullRequestGlyph() } else { Image(systemName: "smallcircle.filled.circle").accessibilityHidden(true) } }
            .foregroundStyle(color).frame(width: 18)
    }
}

struct TwoLines: View {
    let title: String, detail: String
    var dimmed = false
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.body13).foregroundStyle(dimmed ? Palette.lichen : Palette.mist).lineLimit(1)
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
            KindGlyph(isPullRequest: thread.isPullRequest, color: thread.state.color)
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
        case .approved: Text("Approved").foregroundStyle(Palette.undertone)
        case .changesRequested: Text("Changes requested").foregroundStyle(Palette.oxide)
        case .needed: Text("Needs a review")
        case .none: Text("No review yet")
        }
    }
}

extension ThreadState {
    var color: Color { switch self { case .open, .merged: Palette.undertone; case .draft: Palette.lichen; case .closed: Palette.oxide } }
}
