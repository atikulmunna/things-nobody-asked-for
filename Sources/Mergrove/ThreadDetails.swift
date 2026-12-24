import SwiftUI

/// Everything about an issue or pull request besides the conversation: a column beside it, or a grid above it where there's no room.
struct ThreadDetails: View {
    @Environment(Store.self) private var store
    let thread: ThreadDetail
    let wide: Bool

    var body: some View {
        if wide {
            VStack(alignment: .leading, spacing: 16) {
                Group(subviews: sections) { parts in ForEach(parts) { part in if part.id != parts.first?.id { Line() }; part } }
            }
            .frame(width: 216, alignment: .leading)
        }
        else { LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 24, alignment: .topLeading)], alignment: .leading, spacing: 18) { sections } }
    }

    @ViewBuilder private var sections: some View {
        if thread.isPullRequest, thread.isOpen { section("Status") { status } }
        if !thread.reviewers.isEmpty { section("Reviewers") { ForEach(thread.reviewers) { person($0.person, $0.state) } } }
        if thread.isPullRequest {
            section("Size") {
                HStack(spacing: 7) { DiffCount(added: thread.additions, removed: thread.deletions); Text("in \(count(thread.files, "file"))") }
                Text(count(thread.commitCount, "commit"))
            }
        }
        if !thread.tags.isEmpty { section("Labels") { Flow { ForEach(thread.tags, id: \.self) { TagView(tag: $0) } } } }
        if !thread.assignees.isEmpty { section("Assigned to") { ForEach(thread.assignees, id: \.login) { person($0, nil) } } }
        if !thread.linked.isEmpty {
            section(thread.isPullRequest ? "Closes" : "Pull requests") {
                ForEach(thread.linked) { other in
                    Button { store.open(.thread(other.repo, other.number)) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            KindGlyph(isPullRequest: other.isPullRequest, state: other.state)
                            Text("\(other.title) #\(String(other.number))").foregroundStyle(Palette.mist).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        if let milestone = thread.milestone { section("Milestone") { Text(milestone).foregroundStyle(Palette.mist) } }
        if thread.people.count > 1 {
            section("\(thread.peopleCount) people") { Flow(spacing: 5) { ForEach(thread.people, id: \.login) { Avatar(person: $0, size: 22).help($0.login) } } }
        }
    }

    @ViewBuilder private var status: some View {
        switch thread.review {
        case .approved: line("checkmark", "Approved", Palette.green)
        case .changesRequested: line("xmark", "Changes requested", Palette.red)
        case .needed: line("eye", "Needs a review", Palette.amber)
        case .none: line("eye", "No review yet", Palette.lichen)
        }
        let failed = thread.checks.count { $0.phase == .failed }, active = thread.checks.count { $0.phase.isActive }
        if failed > 0 { line("xmark", "\(failed) of \(count(thread.checks.count, "check")) failed", Palette.red) }
        else if active > 0 { line("circle.dotted", "\(active) of \(count(thread.checks.count, "check")) running", Palette.blue) }
        else if !thread.checks.isEmpty { line("checkmark", "\(count(thread.checks.count, "check")) passed", Palette.green) }
        if thread.conflicts { line("xmark", "Conflicts with \(thread.base)", Palette.red) }
        else if thread.mergeStatus == "UNKNOWN" { line("circle.dotted", "Checking for conflicts", Palette.lichen) }
        else { line("checkmark", "No conflicts with \(thread.base)", Palette.green) }
    }
    private func line(_ symbol: String, _ text: String, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(color).frame(width: 14).accessibilityHidden(true)
            Text(text).foregroundStyle(Palette.mist).lineLimit(1).truncationMode(.middle)
        }
    }
    private func person(_ person: Person, _ state: Reviewer.State?) -> some View {
        HStack(spacing: 8) {
            Avatar(person: person, size: 20)
            Text(person.login).foregroundStyle(Palette.mist).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 6)
            switch state {
            case .approved: Text("Approved").foregroundStyle(Palette.green)
            case .changesRequested: Text("Changes").foregroundStyle(Palette.red)
            case .commented: Text("Commented")
            case .dismissed: Text("Dismissed")
            case .asked: Text("Asked")
            case nil: SwiftUI.EmptyView()
            }
        }
    }
    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(title).font(.strong13).foregroundStyle(Palette.mist).padding(.bottom, 1); content() }
            .font(.small).foregroundStyle(Palette.lichen).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "1 file", "2 files".
func count(_ n: Int, _ noun: String, _ many: String? = nil) -> String { "\(n) \(n == 1 ? noun : many ?? noun + "s")" }

struct DiffCount: View {
    let added: Int, removed: Int
    var body: some View {
        HStack(spacing: 5) {
            Text("+\(added)").foregroundStyle(Palette.green)
            Text("−\(removed)").foregroundStyle(Palette.red)
        }
        .monospacedDigit().accessibilityElement().accessibilityLabel("\(added) added, \(removed) removed")
    }
}

/// A label: a dot in the color it has on GitHub, and its name.
struct TagView: View {
    let tag: Tag
    var body: some View {
        // Near-black labels get a grey dot, or there would be none to see.
        let dark = max(tag.hex >> 16 & 0xFF, tag.hex >> 8 & 0xFF, tag.hex & 0xFF) < 0x70
        let color = dark ? Palette.lichen : Color(hex: tag.hex)
        HStack(spacing: 5) {
            Circle().fill(color.mix(with: .white, by: 0.15)).frame(width: 7, height: 7)
            Text(tag.name).foregroundStyle(Palette.lichen).lineLimit(1)
        }
        .font(.small).padding(.trailing, 6).frame(height: 18)
        .accessibilityElement().accessibilityLabel("Label \(tag.name)")
    }
}

/// Lays things out like words, moving to a new line when one is full.
struct Flow: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(subviews, proposal.width ?? .infinity).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, spot) in zip(subviews, place(subviews, bounds.width).spots) {
            view.place(at: CGPoint(x: bounds.minX + spot.minX, y: bounds.minY + spot.minY), proposal: ProposedViewSize(spot.size))
        }
    }
    private func place(_ views: Subviews, _ width: CGFloat) -> (spots: [CGRect], size: CGSize) {
        var spots: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in views {
            let ideal = view.sizeThatFits(.unspecified), size = CGSize(width: min(ideal.width, width), height: ideal.height)
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            spots.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing; line = max(line, size.height); widest = max(widest, x - spacing)
        }
        return (spots, CGSize(width: widest, height: y + line))
    }
}

/// One line of activity between the comments, with its commits underneath if it has any.
struct EventView: View {
    @Environment(Store.self) private var store
    let event: Event, repo: String
    /// Long pushes show their newest commits; the rest are in the Commits tab.
    var showAll: () -> Void = {}

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            mark.foregroundStyle(event.tone == .good ? Palette.green : event.tone == .merged ? Palette.merged : event.tone == .bad ? Palette.red : Palette.lichen)
                .frame(width: 26, height: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                if let route = event.route { Button { store.open(route) } label: { sentence.contentShape(.rect) }.buttonStyle(.plain).pointerStyle(.link) } else { sentence }
                if !event.tags.isEmpty { Flow { ForEach(event.tags, id: \.self) { TagView(tag: $0) } } }
                if !event.commits.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(event.commits.suffix(8)) { CommitLine(commit: $0, repo: repo) }
                        if event.commits.count > 8 {
                            Button("Show all \(event.commits.count) commits", action: showAll).buttonStyle(.plain).foregroundStyle(Palette.blue).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
        .font(.small).frame(maxWidth: 740 + 38, alignment: .leading)
    }

    @ViewBuilder private var mark: some View {
        if event.tone == .merged { MergeGlyph() } else if !event.commits.isEmpty { CommitGlyph() }
        else { Image(systemName: event.symbol).font(.system(size: 10, weight: .medium)) }
    }
    private var sentence: some View {
        var text = AttributedString(event.actor?.login ?? "GitHub")
        text.foregroundColor = Palette.mist; text.font = .system(size: 12, weight: .medium)
        text += AttributedString(" ")
        for word in event.words {
            var part: AttributedString
            switch word {
            case .plain(let string): part = AttributedString(string)
            case .strong(let string): part = AttributedString(string); part.foregroundColor = Palette.mist
            case .code(let string): part = AttributedString(string); part.foregroundColor = Palette.mist; part.font = .system(size: 11.5, design: .monospaced)
            }
            text += part
        }
        text += AttributedString("  \(Format.ago(event.date))")
        return Text(text).foregroundStyle(Palette.lichen).lineSpacing(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(minHeight: 20)
    }
}

/// A commit's message, checks and short id. Opens what it changed.
struct CommitLine: View {
    @Environment(Store.self) private var store
    @State private var hovering = false
    let commit: Commit, repo: String

    var body: some View {
        Button { store.open(.commit(repo, commit.id)) } label: {
            HStack(spacing: 8) {
                Text(commit.headline).foregroundStyle(hovering ? Palette.blue : Palette.mist).lineLimit(1)
                Spacer(minLength: 8)
                if let checks = commit.checks { Ring(checks, size: 12) }
                Text(commit.short).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.lichen)
            }
            .font(.small).frame(height: 24).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
    }
}

struct CommitList: View {
    @Environment(Store.self) private var store
    let thread: ThreadDetail
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 1) {
                ForEach(thread.commits.reversed()) { commit in
                    Row(height: 52) { store.open(.commit(thread.repo, commit.id)) } content: {
                        Avatar(person: commit.author ?? Person(login: commit.name, avatar: nil), size: 24)
                        TwoLines(title: commit.headline, detail: "\(commit.author?.login ?? commit.name), \(Format.ago(commit.date))")
                        Spacer(minLength: 8)
                        if let checks = commit.checks { Ring(checks, size: 14) }
                        Text(commit.short).font(.mono).foregroundStyle(Palette.lichen)
                    }
                }
                if thread.commitCount > thread.commits.count { Text("Showing the newest \(thread.commits.count) of \(thread.commitCount) commits").font(.small).foregroundStyle(Palette.lichen).padding(12) }
            }
            .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 40)
        }
    }
}

/// One commit: its message and what it changed.
struct CommitPage: View {
    @Environment(Store.self) private var store
    let repo: String, sha: String

    var body: some View {
        Loaded("commit/\(repo)/\(sha)") { try await store.github().commit(repo, sha) } content: { commit in
            let parts = commit.commit.message.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let files = (commit.files ?? []).map(\.model), more = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(parts[0]).font(.pageTitle).foregroundStyle(Palette.mist).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Avatar(person: commit.author?.model ?? Person(login: commit.commit.author.name, avatar: nil), size: 20)
                        Text(commit.author?.login ?? commit.commit.author.name).foregroundStyle(Palette.mist)
                        Text(Format.ago(commit.commit.author.date))
                        Button("\(repo.repoName)") { store.open(.repo(repo)) }.buttonStyle(.plain).help("Show \(repo)")
                        Text(String(commit.sha.prefix(7))).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
                        if let stats = commit.stats { DiffCount(added: stats.additions, removed: stats.deletions); Text("in \(count(files.count, "file"))") }
                        Spacer(minLength: 0).layoutPriority(-2)
                        ZoomButtons().ifItFits()
                    }
                    .font(.small).foregroundStyle(Palette.lichen)
                }
                .padding(.horizontal, 30).padding(.top, 16).padding(.bottom, 14).frame(maxWidth: 960, alignment: .leading).frame(maxWidth: .infinity)
                Line()
                ChangesView(files: files, total: files.count, message: more).frame(maxWidth: 960).frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

/// The rest of a commit's message, above its changes and scrolling with them.
struct CommitMessage: View {
    let text: String
    @State private var whole = false

    var body: some View {
        let long = Self.isLong(text)
        VStack(alignment: .leading, spacing: 9) {
            Text(long && !whole ? Self.start(of: text) : text).font(.body13).lineSpacing(3).foregroundStyle(Palette.mist.opacity(0.85)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            if long { Button(whole ? "Show less" : "Show the whole message") { whole.toggle() }.buttonStyle(.plain).font(.small).foregroundStyle(Palette.blue) }
        }
    }

    /// Long messages start folded, so the changes stay in view. One a line or two over is shown whole.
    nonisolated static func isLong(_ message: String) -> Bool { message.split(separator: "\n", omittingEmptySubsequences: false).count > 7 || message.count > 700 }
    /// The first paragraphs that fit in six lines, or the first six lines when even one paragraph is longer.
    nonisolated static func start(of message: String) -> String {
        let lines = message.split(separator: "\n", omittingEmptySubsequences: false).prefix(6)
        let gap = lines.lastIndex { $0.allSatisfy(\.isWhitespace) }
        let whole = gap.map { lines[..<$0] } ?? lines
        let text = (whole.count >= 3 ? whole : lines).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (text.count > 600 ? String(text.prefix(600)) : text) + " …"
    }
}
