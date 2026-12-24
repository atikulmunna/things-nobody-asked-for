import SwiftUI

/// Reads an issue or pull request: the conversation, what changed, and the checks.
struct ThreadPage: View {
    @Environment(Store.self) private var store
    let repo: String, number: Int
    @State var part = ThreadPart.talk
    @State private var jumpToEnd = false
    @State private var wide = false
    /// How many comments to show at least. Very long conversations start with the newest.
    @State private var comments = 0

    var body: some View {
        // Read here as well: a change while the page is loading would otherwise never reach the closures below.
        let _ = (part, wide)
        Loaded("thread/\(repo)/\(number)", amount: comments, every: { $0.checks.contains { $0.phase.isActive } ? 15 : $0.isOpen && $0.canMerge && $0.mergeStatus == "UNKNOWN" ? 4 : nil }) { try await store.github().thread(repo, number, comments: comments > 0 ? comments : store.known("thread/\(repo)/\(number)")) } content: { thread in
            VStack(alignment: .leading, spacing: 0) {
                header(thread).padding(.horizontal, 30).padding(.top, 16).padding(.bottom, 14).frame(maxWidth: wide ? 1080 : 960, alignment: .leading).frame(maxWidth: .infinity)
                Line()
                Group {
                switch part {
                case .talk: conversation(thread)
                case .commits: CommitList(thread: thread)
                case .changes:
                    Loaded("files/\(repo)/\(number)") { try await store.github().files(repo, number) } content: { ChangesView(files: $0, total: thread.files) }
                case .checks: checks(thread)
                }
                }
                .frame(maxWidth: wide ? 1080 : 960).frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 960 } action: { wide = $0 }
    }

    private func header(_ thread: ThreadDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(thread.title).font(.pageTitle).foregroundStyle(Palette.mist).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                KindGlyph(isPullRequest: thread.isPullRequest, state: thread.state)
                Text(thread.state.word).foregroundStyle(thread.state.color(isPullRequest: thread.isPullRequest)).fontWeight(.medium)
                Button("\(repo.repoName) #\(String(number))") { store.open(.repo(repo)) }.buttonStyle(.plain).help("Show \(repo)")
                if thread.isPullRequest {
                    Text("\(Text(thread.head).font(.system(size: 11.5, design: .monospaced))) into \(Text(thread.base).font(.system(size: 11.5, design: .monospaced)))").lineLimit(1).truncationMode(.middle)
                }
            }
            .font(.small).foregroundStyle(Palette.lichen)
            HStack(spacing: 12) {
              if thread.isPullRequest {
                Tabs(items: [(.talk, "Conversation", .talk), (.commits, "Commits \(thread.commitCount)", .commits), (.changes, "Changes \(thread.files)", .changes)] + (thread.checks.isEmpty ? [] : [(.checks, "Checks \(thread.checks.count)", .checks)]), selection: $part)
              }
              Spacer(minLength: 0).layoutPriority(-2)
              if part == .changes { ZoomButtons().ifItFits() }
              ThreadActions(thread: thread) { jumpToEnd = true }
            }
            .padding(.top, 8)
        }
    }

    private func conversation(_ thread: ThreadDetail) -> some View {
        HStack(alignment: .top, spacing: 0) {
            talk(thread)
            if wide {
                Line(vertical: true)
                ScrollView { ThreadDetails(thread: thread, wide: true).padding(.leading, 24).padding(.trailing, 30).padding(.top, 20).padding(.bottom, 24) }.scrollIndicators(.never).fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    private func talk(_ thread: ThreadDetail) -> some View {
        ScrollViewReader { scroll in
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !wide {
                    ThreadDetails(thread: thread, wide: false).padding(.bottom, 18)
                    Line().padding(.bottom, 20)
                }
                RemarkView(remark: Remark(id: "body", author: thread.author, date: thread.created, body: thread.body.isEmpty ? "*No description*" : thread.body), repo: repo).padding(.bottom, 18)
                if thread.hasEarlierComments || thread.hidden != nil { earlier(thread).padding(.bottom, 18) }
                // Every comment and every run of activity between two comments is a part of its own.
                let entries = thread.entries
                ForEach(Array(entries.enumerated()), id: \.element.id) { i, entry in
                    switch entry {
                    case .remark(let remark):
                        VStack(alignment: .leading, spacing: 18) { Line(); RemarkView(remark: remark, repo: repo) }.padding(.bottom, 18)
                    case .event(let event):
                        VStack(alignment: .leading, spacing: 14) {
                            if i == 0 || entries[i - 1].isRemark { Line() }
                            EventView(event: event, repo: repo) { withAnimation(.snappy(duration: 0.28)) { part = .commits } }
                        }
                        .padding(.bottom, i + 1 < entries.count && entries[i + 1].isRemark ? 14 : 10)
                    }
                }
            }
            .padding(.horizontal, 30).padding(.top, 18).padding(.bottom, 24).frame(maxWidth: .infinity, alignment: .leading)
          }
          .safeAreaInset(edge: .bottom, spacing: 0) { Composer(repo: repo, number: number) { jumpToEnd = true } }
          // Whatever you just did shows up at the end, which may be out of sight.
          .onChange(of: thread.entries.last?.id) {
              if jumpToEnd, let last = thread.entries.last { jumpToEnd = false; withAnimation(.smooth) { scroll.scrollTo(last.id, anchor: .bottom) } }
          }
        }
    }

    /// Where the start of a very long conversation is left out.
    private func earlier(_ thread: ThreadDetail) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Line()
            VStack(alignment: .leading, spacing: 8) {
                if thread.hasEarlierComments {
                    HStack(spacing: 10) {
                        Button("Show earlier comments") { comments = thread.shownComments + 100 }.buttonStyle(Solid()).disabled(comments > thread.shownComments)
                        Text("\(thread.shownComments.formatted()) of \(thread.commentCount.formatted())").monospacedDigit()
                        if comments > thread.shownComments { ProgressView().controlSize(.mini) }
                    }
                }
                if let hidden = thread.hidden { Text(hidden) }
            }
            .font(.small).foregroundStyle(Palette.lichen).padding(.leading, 38)
        }
    }

    private func checks(_ thread: ThreadDetail) -> some View {
        ScrollView {
            LazyVStack(spacing: 1) {
                ForEach(thread.checks) { check in
                    Row(height: 48) {
                        if let run = check.run { store.open(.run(repo, run)) } else if let url = check.url { NSWorkspace.shared.open(url) }
                    } content: {
                        Ring(check.phase, size: 16).frame(width: 20)
                        TwoLines(title: check.name, detail: check.workflow ?? check.url?.host() ?? "Outside GitHub")
                        Spacer()
                        if check.run == nil { Image(systemName: "arrow.up.forward").font(.system(size: 10)).foregroundStyle(Palette.lichen).help("Opens in your browser").accessibilityLabel("Opens in your browser") }
                        if let length = check.length { Text(Format.duration(length)).font(.small).foregroundStyle(Palette.lichen).monospacedDigit() }
                    }
                }
            }
            .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 40)
        }
    }
}

struct RemarkView: View {
    let remark: Remark, repo: String

    private static var known: [String: [DiffLine]] = [:]
    private static func context(_ hunk: String, _ path: String) -> [DiffLine] {
        if let lines = known[path + hunk] { return lines }
        if known.count > 200 { known.removeAll() }
        let lines = Array(DiffLine.parse(hunk, path: path).filter { $0.kind != .hunk }.suffix(5))
        known[path + hunk] = lines
        return lines
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(person: remark.author)
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    Text(remark.author?.login ?? "Deleted account").font(.strong13).foregroundStyle(Palette.mist)
                    switch remark.verdict {
                    case .approved: Text("approved this").foregroundStyle(Palette.green)
                    case .changesRequested: Text("asked for changes").foregroundStyle(Palette.red)
                    case nil: EmptyView()
                    }
                    Text(Format.ago(remark.date)).foregroundStyle(Palette.lichen)
                    if remark.resolved { Text("Resolved").foregroundStyle(Palette.lichen) }
                }
                .font(.small).frame(minHeight: 26)
                if let path = remark.path {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(path).font(.mono).foregroundStyle(Palette.lichen).lineLimit(1).truncationMode(.head).padding(.horizontal, 12).padding(.vertical, 8)
                        // The comment is about the last line; a few before it give the context.
                        ForEach(Array(Self.context(remark.hunk ?? "", path).enumerated()), id: \.offset) { DiffRow(line: $1) }
                    }
                    .padding(.bottom, 8).background { Rectangle().fill(Palette.surface) }.clipShape(.rect(cornerRadius: 10))
                }
                if !remark.body.isEmpty { MarkdownView(source: remark.body, repo: repo) }
                ForEach(remark.replies) { RemarkView(remark: $0, repo: repo).padding(.top, 10) }
                if remark.hiddenReplies > 0 { Text("\(count(remark.hiddenReplies, "later reply", "later replies")) not shown").font(.small).foregroundStyle(Palette.lichen).padding(.top, 4) }
            }
        }
    }
}

struct ChangesView: View {
    let files: [FileChange]
    let total: Int
    var message = ""
    /// Files flipped from their default: big ones start closed, the rest open.
    @State private var flipped: Set<String> = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                if !message.isEmpty { CommitMessage(text: message).padding(.horizontal, 12).padding(.bottom, 14) }
                ForEach(Array(files.enumerated()), id: \.element.id) { f, file in
                    let open = (file.lines.count <= 400) != flipped.contains(file.id)
                    Section {
                        if open {
                            if file.lines.isEmpty { Text("GitHub doesn't show the difference for this file").font(.small).foregroundStyle(Palette.lichen).padding(.leading, 42).padding(.vertical, 8) }
                            // Row ids have to differ between files as well, or the lazy stack leaves holes.
                            // A first part without a title needs no gap for one.
                            let first = file.lines.first.map { $0.kind == .hunk && $0.text.isEmpty } == true ? 1 : 0
                            ForEach(file.lines.indices.dropFirst(first).map { [f, $0] }, id: \.self) { DiffRow(line: file.lines[$0[1]]) }
                            Color.clear.frame(height: 22)
                        }
                    } header: { header(file, open) }
                }
                if total > files.count { Text("Showing the first \(files.count) of \(total) files").font(.small).foregroundStyle(Palette.lichen).padding(12) }
            }
            .padding(.horizontal, 18).padding(.top, message.isEmpty ? 10 : 18).padding(.bottom, 40)
        }
    }

    private func header(_ file: FileChange, _ open: Bool) -> some View {
        Button { withAnimation(.snappy(duration: 0.22)) { if flipped.remove(file.id) == nil { flipped.insert(file.id) } } } label: {
            HStack(spacing: 9) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .medium)).rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(Palette.lichen).frame(width: 14)
                Text(file.previous.map { "\($0) to \(file.id)" } ?? file.id).font(.mono).foregroundStyle(Palette.mist).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 12)
                if file.additions > 0 { Text("+\(file.additions)").foregroundStyle(Palette.green) }
                if file.deletions > 0 { Text("−\(file.deletions)").foregroundStyle(Palette.red) }
            }
            .font(.small).monospacedDigit().padding(.horizontal, 12).frame(height: 36)
            .background(Palette.surface, in: .rect(cornerRadius: 9)).padding(.vertical, 3).background(Palette.base).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityHint(open ? "Hides changes" : "Shows changes")
    }
}

struct DiffRow: View {
    @Environment(\.codeSize) private var size
    let line: DiffLine
    /// The columns grow with the numbers in them.
    private func wide(_ width: Double) -> Double { width * size / CodeSize.normal }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if line.kind == .hunk {
                Text(line.text.isEmpty ? " " : line.text).foregroundStyle(Palette.lichen.opacity(0.8)).lineLimit(1).padding(.leading, wide(98)).padding(.vertical, 7)
            } else {
                number(line.old); number(line.new)
                Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ").frame(width: wide(18))
                    .foregroundStyle(line.kind == .added ? Palette.green : Palette.red)
                Text(line.text.isEmpty ? AttributedString(" ") : Syntax.colored(line.text, line.paint, strength: line.kind == .same ? 0.8 : 1)).foregroundStyle(Palette.mist.opacity(line.kind == .same ? 0.7 : 0.95))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: size, design: .monospaced)).padding(.vertical, 1.5)
        .background { Rectangle().fill(line.kind == .added ? Palette.added : line.kind == .removed ? Palette.removed : .clear) }
    }
    private func number(_ n: Int?) -> some View {
        Text(n.map(String.init) ?? "").foregroundStyle(Palette.lichen.opacity(0.85)).frame(width: wide(40), alignment: .trailing)
    }
}
