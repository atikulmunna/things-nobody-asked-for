import SwiftUI

// MARK: Buttons and tabs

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

struct PinButton: View {
    @Environment(Store.self) private var store
    let id: String, pinned: Bool
    var body: some View {
        Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.fill" : "pin") { store.togglePin(id) }
            .labelStyle(.iconOnly).buttonStyle(.plain).font(.system(size: 12)).frame(width: 32, height: 32).contentShape(.rect)
            .contentTransition(.symbolEffect(.replace))
            .foregroundStyle(pinned ? Palette.mist : Palette.lichen.opacity(0.7)).help(pinned ? "Unpin" : "Pin")
    }
}

/// The small picture in front of a tab's name, the same ones GitHub uses.
enum TabIcon {
    case readme, pulls, issues, runs, code, releases, people, talk, commits, changes, checks
    @MainActor @ViewBuilder var view: some View {
        switch self {
        case .pulls: PullRequestGlyph()
        case .commits: CommitGlyph()
        case .changes: ChangesGlyph()
        default: Image(systemName: symbol).font(.system(size: self == .talk ? 10 : 11.5, weight: .medium)).frame(minWidth: 14).accessibilityHidden(true)
        }
    }
    var symbol: String {
        switch self {
        case .readme: "book"
        case .issues: "smallcircle.filled.circle"
        case .runs: "play.circle"
        case .code: "chevron.left.chevron.right"
        case .releases: "tag"
        case .people: "person.2"
        case .talk: "bubble.left.and.bubble.right"
        case .checks: "checklist"
        case .pulls, .commits, .changes: ""
        }
    }
}

/// Tabs with a pill that slides to the chosen one.
struct Tabs<Tag: Hashable>: View {
    let items: [(tag: Tag, title: String, icon: TabIcon?)]
    @Binding var selection: Tag
    @Namespace private var space

    init(items: [(Tag, String, TabIcon)], selection: Binding<Tag>) { self.items = items.map { ($0, $1, $2) }; _selection = selection }
    init(items: [(Tag, String)], selection: Binding<Tag>) { self.items = items.map { ($0, $1, nil) }; _selection = selection }

    var body: some View {
        // Without room for every name, only the open tab keeps its own. A cut-off name says less than an icon.
        ViewThatFits(in: .horizontal) { row(named: true); row(named: false) }.padding(.leading, -12)
    }

    private func row(named: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.tag) { item in
                let chosen = item.tag == selection, named = named || chosen || item.icon == nil
                Button { withAnimation(.snappy(duration: 0.28)) { selection = item.tag } } label: {
                    HStack(spacing: 6) {
                        if let icon = item.icon { icon.view }
                        if named { Text(item.title).font(.strong13).monospacedDigit().lineLimit(1).contentTransition(.numericText()) }
                    }
                        .foregroundStyle(chosen ? Palette.mist : Palette.lichen)
                        .padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 28)
                        .background { if chosen { Capsule().fill(Palette.raised).matchedGeometryEffect(id: "pill", in: space) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain).help(named ? "" : item.title).accessibilityLabel(item.title)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }
}

/// A full-width row that lights up under the pointer.
struct Row<Content: View>: View {
    @State private var hovering = false
    var selected = false
    var height: CGFloat? = 40
    var radius: CGFloat = 10
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) { content }
                .font(.body13).padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
                .background(selected ? Palette.raised : hovering ? Palette.surface : .clear, in: .rect(cornerRadius: radius))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

// MARK: What lists are made of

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
