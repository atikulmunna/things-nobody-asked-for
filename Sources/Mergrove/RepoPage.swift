import SwiftUI

struct RepoPage: View {
    @Environment(Store.self) private var store
    let id: String
    /// How many rows to show at least, by list. "Show more" adds a page.
    @State private var rows: [String: Int] = [:]
    @State var tab: RepoTab
    /// The branch or commit the readme and the files come from.
    @State var ref = "HEAD"
    @State private var open = true
    @State private var showsCode = false

    private var repo: Repo { store.repos[id] ?? Repo(id: id) }
    /// Whose it is and what it was forked from, where that isn't obvious.
    private var origin: String? {
        if let original = store.original(of: repo) { return "\(repo.owner)'s fork of your \(original.repoName)" }
        let shared = store.sharedOrder.contains(id) ? "Shared by \(repo.owner)" : nil
        return [shared, repo.parent.map { shared == nil ? "Fork of \($0)" : "a fork of \($0)" }].compactMap(\.self).joined(separator: ", ").nonEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    (store.needsOwner(id) ? Text("\(Text(repo.owner + "/").foregroundStyle(Palette.lichen))\(repo.name)") : Text(repo.name)).font(.pageTitle).foregroundStyle(Palette.mist).textSelection(.enabled)
                    RepoMarks(repo: repo, size: 11)
                    Stars(repo: repo, size: 11)
                    PinButton(id: id, pinned: store.isPinned(id))
                    Spacer()
                    if let run = repo.run {
                        Button { store.open(.run(id, run.id)) } label: {
                            HStack(spacing: 8) {
                                Ring(run.arcs, size: 18)
                                Text(run.phase.isActive ? "\(run.workflow) is running" : "\(run.workflow) \(run.phase.spoken.lowercased())").font(.small).lineLimit(1)
                            }
                            .foregroundStyle(run.phase == .failed ? Palette.red : Palette.lichen)
                            .padding(.leading, 7).padding(.trailing, 12).padding(.vertical, 6)
                            .background(Palette.surface, in: .capsule).contentShape(.capsule)
                        }
                        .buttonStyle(Press()).help("Show this run")
                    }
                }
                if let origin { Text(origin).font(.small).foregroundStyle(Palette.lichen) }
                if let about = repo.about, !about.isEmpty { Text(about).font(.body13).foregroundStyle(Palette.lichen).lineLimit(2) }
                if store.sharedOrder.contains(id) {
                    // The room is kept, so that the tabs don't move when the answer comes.
                    Loaded("part/\(id)", every: \.pause, quiet: true) { try await store.part(id) } content: { ContributionView(part: $0) }
                        .frame(height: ContributionView.height, alignment: .bottom).padding(.top, 8)
                }
                HStack {
                    Tabs(items: [(.readme, "Readme", .readme), (.pulls, count("Pull requests", repo.pullRequests), .pulls), (.issues, count("Issues", repo.issues), .issues),
                                 (.runs, "Runs", .runs), (.code, "Code", .code), (.releases, "Releases", .releases), (.people, "People", .people)], selection: $tab)
                    Spacer(minLength: 0).layoutPriority(-2)
                    if showsCode { ZoomButtons().ifItFits() }
                    if tab == .pulls || tab == .issues { Tabs(items: [(true, "Open"), (false, "Closed")], selection: $open) }
                    if tab == .readme || tab == .code { BranchButton(repo: id, ref: $ref) }
                }
                .padding(.top, 10)
            }
            .padding(.horizontal, 30).padding(.top, 16).padding(.bottom, 12)
            .frame(maxWidth: 1040).frame(maxWidth: .infinity)
            Line()
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onPreferenceChange(ShowsCode.self) { showsCode = $0 }
        .onAppear { store.loadCounts() }
        .onChange(of: Route.repo(id, tab, ref: ref)) { store.moved(to: $1) }
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .readme:
            page {
                HStack(alignment: .top, spacing: 36) {
                    Loaded("readme/\(id)/\(ref)") { try await store.github().readme(id, ref: ref) } content: { text in
                        MarkdownView(source: text, repo: id, ref: ref, breaks: false, skipTitle: repo.name).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    AboutColumn(repo: repo, tab: $tab)
                }
            }
            .id(ref)
        case .pulls:
            let key = "pulls/\(id)/\(open)"
            Loaded(key, amount: rows[key] ?? 0) { try await store.github().pulls(id, open: open, count: rows[key] ?? store.known(key)) } content: { list($0, key, "pull requests") }
        case .issues:
            let key = "issues/\(id)/\(open)"
            Loaded(key, amount: rows[key] ?? 0) { try await store.github().issues(id, open: open, count: rows[key] ?? store.known(key)) } content: { list($0, key, "issues") }
        case .runs:
            let key = "runs/\(id)"
            Loaded(key, amount: rows[key] ?? 0, every: { $0.items.contains { $0.phase.isActive } ? 8 : 30 }) { try await store.github().runs(id, count: rows[key] ?? store.known(key)) } content: { runs in
                page(inset: 18) {
                    LazyVStack(spacing: 1) {
                        ForEach(runs.items) { RunRow(repo: id, run: $0) }
                        more(runs, key, 40)
                        if runs.items.isEmpty { Empty(text: "No workflow has run here yet") }
                    }
                }
            }
        case .code: CodeBrowser(repo: id, ref: ref).id(ref)
        case .releases:
            let key = "releases/\(id)"
            Loaded(key, amount: rows[key] ?? 0) { try await store.github().releases(id, count: rows[key] ?? store.known(key)) } content: { releases in
                page(inset: 18) {
                    LazyVStack(spacing: 1) {
                        ForEach(releases.items) { ReleaseRow(repo: id, release: $0) }
                        more(releases, key, 30)
                        if releases.items.isEmpty { Empty(text: "Nothing has been released here yet") }
                    }
                }
            }
        case .people:
            let key = "contributors/\(id)"
            page(inset: 18) {
                VStack(alignment: .leading, spacing: 26) {
                    if repo.canWrite { AccessList(repo: repo) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Contributors").font(.strong13).foregroundStyle(Palette.mist).frame(height: 28).padding(.horizontal, 12)
                        Loaded(key, amount: rows[key] ?? 0) { try await store.github().contributors(id, count: rows[key] ?? store.known(key)) } content: { people in
                            LazyVStack(spacing: 1) {
                                ForEach(people.items) { ContributorRow(contributor: $0, most: people.items[0].commits) }
                                more(people, key, 100)
                                if people.items.isEmpty { Empty(text: "Nobody has committed here yet") }
                            }
                        }
                    }
                }
            }
        }
    }

    private func list(_ threads: Listing<ThreadSummary>, _ key: String, _ kind: String) -> some View {
        page(inset: 18) {
            LazyVStack(spacing: 1) {
                ForEach(threads.items) { ThreadRow(thread: $0, inRepo: true) }
                more(threads, key, 50)
                if threads.items.isEmpty { Empty(text: "No \(open ? "open" : "closed") \(kind)") }
            }
        }
    }
    @ViewBuilder private func more<Item>(_ list: Listing<Item>, _ key: String, _ step: Int) -> some View {
        if list.hasMore { MoreRow(list: list, loading: (rows[key] ?? 0) > list.count) { rows[key] = list.count + step } }
    }
    private func page(inset: CGFloat = 30, @ViewBuilder _ content: () -> some View) -> some View {
        ScrollView { content().padding(.horizontal, inset).padding(.top, inset > 18 ? 20 : 10).padding(.bottom, 40).frame(maxWidth: 1040).frame(maxWidth: .infinity) }
    }
    private func count(_ title: String, _ n: Int) -> String { n > 0 ? "\(title) \(n.formatted(.number.notation(.compactName)))" : title }
}

private struct RunRow: View {
    @Environment(Store.self) private var store
    let repo: String, run: Run
    var body: some View {
        Row(height: 52) { store.open(.run(repo, run.id)) } content: {
            Ring(run.phase, size: 16).frame(width: 20)
            TwoLines(title: run.title ?? run.workflow, detail: "\(run.workflow) on \(run.branch)")
            Spacer(minLength: 12)
            if let finished = run.finished { Text(Format.duration(finished.timeIntervalSince(run.started))).font(.small).foregroundStyle(Palette.lichen).monospacedDigit() }
            Text(Format.ago(run.started)).font(.small).foregroundStyle(Palette.lichen).frame(width: 96, alignment: .trailing)
        }
    }
}

/// A file, folder or branch reached through a link.
struct FilePage: View {
    @Environment(Store.self) private var store
    let repo: String, path: String, ref: String
    var body: some View {
        Loaded("place/\(repo)/\(ref)/\(path)") { try await store.github().place(repo, path, ref: ref, main: store.repos[repo]?.defaultBranch) } content: { place in
            if place.path.isEmpty { RepoPage(id: repo, tab: .readme, ref: place.ref) } else { FileView(repo: repo, path: place.path, ref: place.ref) }
        }
    }
}

/// A file with its neighbours beside it.
private struct FileView: View {
    @Environment(Store.self) private var store
    let repo: String, path: String, ref: String
    @State private var showsCode = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(path.repoName).font(.pageTitle).foregroundStyle(Palette.mist)
                    Button("\(repo.repoName)\(ref == "HEAD" ? "" : " at \(ref.prefix(12))")") { store.open(.repo(repo, .code, ref: ref)) }.buttonStyle(.plain).font(.small).foregroundStyle(Palette.lichen)
                }
                Spacer(minLength: 12)
                if showsCode { ZoomButtons() }
            }
            .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 14)
            Line()
            CodeBrowser(repo: repo, ref: ref, folder: path.split(separator: "/").dropLast().joined(separator: "/"), file: path)
        }
        .onPreferenceChange(ShowsCode.self) { showsCode = $0 }
    }
}

struct CodeBrowser: View {
    @Environment(Store.self) private var store
    let repo: String
    var ref = "HEAD"
    @State var folder = ""
    @State var file: String?

    var body: some View {
        HStack(spacing: 0) {
            Loaded("folder/\(repo)/\(ref)/\(folder)") { try await store.github().folder(repo, folder, ref: ref) } content: { entries in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if !folder.isEmpty {
                            Row(height: 30) { folder = folder.split(separator: "/").dropLast().joined(separator: "/") } content: {
                                Image(systemName: "chevron.left").font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.lichen).frame(width: 16)
                                Text(folder.repoName).foregroundStyle(Palette.lichen).lineLimit(1)
                            }
                        }
                        ForEach(entries) { entry in
                            Row(selected: file == entry.path, height: 30) { if entry.isFolder { folder = entry.path } else { file = entry.path } } content: {
                                Image(systemName: entry.isFolder ? "folder" : "doc").font(.system(size: 11)).foregroundStyle(Palette.lichen).frame(width: 16)
                                Text(entry.name).foregroundStyle(Palette.mist).lineLimit(1).truncationMode(.middle)
                            }
                        }
                    }
                    .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 24)
                }
                // A link can also lead to a folder.
                .onAppear { if let file, entries.contains(where: { $0.path == file && $0.isFolder }) { folder = file; self.file = nil } }
            }
            .frame(width: 270)
            Line(vertical: true)
            Group {
                if let file {
                    Loaded("file/\(repo)/\(ref)/\(file)") { try await store.github().code(repo, file, ref: ref) } content: { viewer(file, $0) }
                } else { Empty(text: "Pick a file") }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder private func viewer(_ path: String, _ code: CodeFile) -> some View {
        let data = code.data
        if let image = ["png", "jpg", "jpeg", "gif", "webp", "svg", "icns", "ico"].contains((path as NSString).pathExtension.lowercased()) ? NSImage(data: data) : nil {
            Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: image.size.width, maxHeight: image.size.height).padding(30)
        } else if path.lowercased().hasSuffix(".md") {
            ScrollView { MarkdownView(source: String(decoding: data, as: UTF8.self), repo: repo, ref: ref, folder: path.split(separator: "/").dropLast().joined(separator: "/"), breaks: false).padding(30).frame(maxWidth: .infinity, alignment: .leading) }
        } else if code.lines.isEmpty {
            Empty(text: "This file can't be shown as text")
        } else {
            TextPane(lines: code.lines, paint: code.paint).preference(key: ShowsCode.self, value: true)
        }
    }
}
