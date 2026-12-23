import SwiftUI

struct Branch: Identifiable, Equatable, Sendable {
    let name: String, updated: Date?
    var id: String { name }
}

struct Branches: Sendable {
    /// The one you see without choosing, usually "main".
    let main: String?
    let found: [Branch], total: Int
    var isComplete: Bool { found.count >= total }

    /// The default branch always comes first, even when it isn't among the ones GitHub sent. Not in the results of a search.
    init(main: String?, found: [Branch], total: Int, searched: Bool = false) {
        // GitHub can't sort branches by date, so that only works once all of them are here.
        let sorted = found.count >= total ? found.sorted { ($0.updated ?? .distantPast, $1.name) > ($1.updated ?? .distantPast, $0.name) } : found
        self.main = main; self.total = total
        let first = sorted.first { $0.name == main } ?? (searched || total == 0 ? nil : main.map { Branch(name: $0, updated: nil) })
        self.found = [first].compactMap(\.self) + sorted.filter { $0.name != main }
    }
    func matching(_ search: String) -> [Branch] {
        search.isEmpty ? found : found.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }
}

extension API {
    struct BranchAnswer: Decodable, Sendable {
        struct Name: Decodable, Sendable { let name: String }
        struct Ref: Decodable, Sendable { struct Commit: Decodable, Sendable { let committedDate: Date? }; let name: String, target: Commit? }
        struct Refs: Decodable, Sendable { let totalCount: Int, nodes: [Ref] }
        struct Body: Decodable, Sendable { let defaultBranchRef: Name?, refs: Refs? }
        let repository: Body?

        func model(searched: Bool) -> Branches? {
            repository.map { Branches(main: $0.defaultBranchRef?.name, found: $0.refs?.nodes.map { Branch(name: $0.name, updated: $0.target?.committedDate) } ?? [], total: $0.refs?.totalCount ?? 0, searched: searched) }
        }
    }
    static let branches = """
        query($o:String!,$n:String!,$q:String){repository(owner:$o,name:$n){defaultBranchRef{name}
        refs(refPrefix:"refs/heads/",first:100,query:$q,orderBy:{field:ALPHABETICAL,direction:ASC}){totalCount nodes{name target{... on Commit{committedDate}}}}}}
        """
    struct GitRef: Decodable, Sendable { let ref: String }

    /// Branch names can contain slashes, so in "feature/x/docs/a.md" only the list of branches tells where the name ends.
    static func split(_ text: String, branches: [String]) -> (ref: String, path: String)? {
        guard let name = branches.filter({ text == $0 || text.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }) else { return nil }
        return (name, String(text.dropFirst(name.count + 1)))
    }
}

struct BranchGlyph: View {
    var body: some View {
        Path { p in
            p.addEllipse(in: CGRect(x: 1.6, y: 1, width: 3.6, height: 3.6))
            p.move(to: CGPoint(x: 3.4, y: 4.6)); p.addLine(to: CGPoint(x: 3.4, y: 9.4))
            p.addEllipse(in: CGRect(x: 1.6, y: 9.4, width: 3.6, height: 3.6))
            p.addEllipse(in: CGRect(x: 8.8, y: 1, width: 3.6, height: 3.6))
            p.move(to: CGPoint(x: 10.6, y: 4.6))
            p.addCurve(to: CGPoint(x: 3.4, y: 9.2), control1: CGPoint(x: 10.6, y: 7.6), control2: CGPoint(x: 3.4, y: 6.2))
        }
        .stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
        .frame(width: 14, height: 14).accessibilityHidden(true)
    }
}

/// Shows which branch the readme and the files come from, and changes it.
struct BranchButton: View {
    @Environment(Store.self) private var store
    let repo: String
    @Binding var ref: String
    @State private var isOpen = false
    @State private var main: String?

    private var name: String { ref == "HEAD" ? store.repos[repo]?.defaultBranch ?? main ?? "Main branch" : ref }

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 6) {
                BranchGlyph()
                // A commit's full number says no more than its start.
                Text(name.count == 40 && name.allSatisfy(\.isHexDigit) ? String(name.prefix(7)) : name).font(.strong13).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(Palette.lichen).padding(.leading, 1)
            }
            .foregroundStyle(Palette.mist)
            .padding(.horizontal, 12).padding(.vertical, 6).frame(maxWidth: 230).fixedSize(horizontal: true, vertical: false)
            .background(Palette.surface, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(Press()).help("Switch branches").accessibilityLabel("Branch: \(name)")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            BranchList(repo: repo, current: name) { chosen, isMain in
                isOpen = false
                ref = isMain ? "HEAD" : chosen
            }
            .environment(store)
        }
        .task(id: "\(repo) \(store.ready)") { if store.repos[repo]?.defaultBranch == nil { main = try? await store.branches(repo).main } }
    }
}

struct BranchList: View {
    @Environment(Store.self) private var store
    let repo: String, current: String
    let choose: (_ name: String, _ isMain: Bool) -> Void
    @State private var search = ""
    @State private var all: Branches?
    /// What GitHub found, when there are too many branches to have them all here.
    @State private var answer: Branches?
    @State private var problem: String?
    @State private var marked: String?
    @FocusState private var focused: Bool

    private var rows: [Branch] {
        guard let all else { return [] }
        return all.isComplete || search.isEmpty ? all.matching(search) : answer?.found ?? all.matching(search)
    }
    /// How many more there are than the list shows.
    private var hidden: Int {
        guard let all, !all.isComplete else { return 0 }
        let shown = search.isEmpty ? all : answer
        return shown.map { $0.total - $0.found.count } ?? 0
    }

    var body: some View {
        VStack(spacing: 0) {
            if let all {
                if all.total > 12 {
                    TextField("Find a branch", text: $search).textFieldStyle(.plain).font(.body13).focused($focused)
                        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 11)
                        .onSubmit(pick)
                    Line()
                }
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(spacing: 1) {
                            ForEach(rows) { row($0, all.main) }
                            if rows.isEmpty { note("No branch has that in its name") }
                            if hidden > 0 { note("\(hidden.formatted()) more. Type part of a name to find one.") }
                        }
                        .padding(6)
                    }
                    .frame(height: min(CGFloat(max(rows.count, 1)) * 32 + 11 + (hidden > 0 ? 34 : 0), 330))
                    .onChange(of: marked) { if let marked { reader.scrollTo(marked) } }
                }
            } else if let problem { note(problem).padding(8) }
            else { ProgressView().controlSize(.small).padding(24) }
        }
        // Repositories with many branches tend to have long names for them.
        .frame(width: all.map { $0.total > 12 } ?? false ? 400 : 300)
        .focusable(all.map { $0.total <= 12 } ?? false).focusEffectDisabled().focused($focused)
        .onKeyPress(.downArrow) { move(1) }.onKeyPress(.upArrow) { move(-1) }.onKeyPress(.return) { pick(); return .handled }
        .task {
            if let known = store.kept["branches/\(repo)"] as? Branches { all = known }
            do { all = try await store.branches(repo) }
            catch { if all == nil { problem = (error as? GitHubError)?.message ?? "GitHub's answer couldn't be read" } }
            marked = marked ?? current; focused = true
        }
        .task(id: search) {
            marked = search.isEmpty ? current : rows.first?.name
            guard let all, !all.isComplete, !search.isEmpty else { answer = nil; return }
            try? await Task.sleep(for: .seconds(0.25))
            guard !Task.isCancelled, let found = try? await store.branches(repo, search: search), !Task.isCancelled else { return }
            answer = found; marked = found.found.first?.name
        }
    }

    private func row(_ branch: Branch, _ main: String?) -> some View {
        Row(selected: marked == branch.name, height: 31) { choose(branch.name, branch.name == main) } content: {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.undertone).opacity(branch.name == current ? 1 : 0).frame(width: 12)
            Text(branch.name).foregroundStyle(Palette.mist).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Text(branch.name == main ? "Default" : branch.updated.map { Format.ago($0) } ?? "").font(.small).foregroundStyle(Palette.lichen).lineLimit(1).fixedSize()
        }
        .id(branch.name).accessibilityAddTraits(branch.name == current ? .isSelected : [])
    }
    private func note(_ text: String) -> some View {
        Text(text).font(.small).foregroundStyle(Palette.lichen).multilineTextAlignment(.center).padding(.vertical, 8).frame(maxWidth: .infinity)
    }
    private func move(_ step: Int) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        let now = rows.firstIndex { $0.name == marked } ?? (step > 0 ? -1 : rows.count)
        marked = rows[min(max(now + step, 0), rows.count - 1)].name
        return .handled
    }
    private func pick() {
        guard let row = rows.first(where: { $0.name == marked }) else { return }
        choose(row.name, row.name == all?.main)
    }
}
