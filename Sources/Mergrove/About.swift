import SwiftUI

/// What the web shows beside a readme.
struct About: Equatable, Sendable {
    var releases = 0, latest: ReleaseSummary?
    var languages: [LanguageBar.Part] = []
    var contributors: [Contributor] = [], hasMoreContributors = false
    /// Nil if you may not see it.
    var members: [Access.Member]?
}

extension API {
    struct AboutAnswer: Decodable, Sendable {
        struct Name: Decodable, Sendable { let name: String }
        struct Edge: Decodable, Sendable { let size: Int, node: Name }
        struct Languages: Decodable, Sendable { let totalSize: Int, edges: [Edge] }
        struct Body: Decodable, Sendable { let languages: Languages?, releases: Nodes<ReleaseItem>?, latestRelease: ReleaseItem? }
        let repository: Body?

        var model: About? {
            repository.map { About(releases: $0.releases?.totalCount ?? 0, latest: ($0.latestRelease ?? $0.releases?.nodes.first)?.model, languages: LanguageBar.parts($0.languages?.edges.map { ($0.node.name, $0.size) } ?? [], of: $0.languages?.totalSize ?? 0)) }
        }
    }
    static let about = """
        query($o:String!,$n:String!){repository(owner:$o,name:$n){languages(first:10,orderBy:{field:SIZE,direction:DESC}){totalSize edges{size node{name}}}
        releases(first:1,orderBy:{field:CREATED_AT,direction:DESC}){totalCount nodes{\(releaseItem)}} latestRelease{\(releaseItem)}}}
        """
}

/// One bar for everything, and what its colors stand for.
struct LanguageBar: View {
    /// Without a name it's the rest.
    struct Part: Equatable, Sendable { let name: String?, share: Double; var help = "" }
    let parts: [Part], columns: Int

    /// The five biggest, as many as there are colors, and the rest together. Worked out away from the main thread.
    nonisolated static func parts(_ sizes: [(name: String, size: Int)], of total: Int) -> [Part] {
        guard total > 0 else { return [] }
        let shown = sizes.filter { $0.size > 0 }.prefix(Palette.languages.count).map { Part(name: $0.name, share: Double($0.size) / Double(total)) }, rest = 1 - shown.reduce(0) { $0 + $1.share }
        return shown + (rest > 0.0005 ? [Part(name: nil, share: rest)] : [])
    }
    private func color(_ i: Int) -> Color { parts[i].name == nil ? Palette.track : Palette.languages[i % Palette.languages.count] }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            GeometryReader { room in
                let free = room.size.width - 2 * Double(parts.count - 1)
                HStack(spacing: 2) { ForEach(parts.indices, id: \.self) { i in Rectangle().fill(color(i)).frame(width: max(2, free * parts[i].share)) } }.clipShape(.capsule)
            }
            .frame(height: 8)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 12, alignment: .leading), count: columns), alignment: .leading, spacing: 8) {
                ForEach(parts.indices, id: \.self) { i in
                    HStack(spacing: 6) {
                        Circle().fill(color(i)).frame(width: 7, height: 7)
                        Text(parts[i].name ?? "Other").foregroundStyle(Palette.mist)
                        Text(parts[i].share < 0.01 ? "under 1%" : "\(Int((parts[i].share * 100).rounded()))%").foregroundStyle(Palette.lichen).monospacedDigit().fixedSize()
                    }
                    .font(.small).lineLimit(1).accessibilityElement(children: .combine).help(parts[i].help)
                }
            }
        }
    }
}

/// Beside the readme: the latest release, who works on it, and what it's written in.
struct AboutColumn: View {
    static let width = 218.0
    @Environment(Store.self) private var store
    let repo: Repo
    @Binding var tab: RepoTab
    /// Which half of the People tab.
    @Binding var access: Bool

    var body: some View {
        // Once it's known that you can change the repository, there is more to ask.
        Loaded("about/\(repo.id)", amount: repo.canWrite ? 1 : 0, quiet: true) { try await store.about(repo.id) } content: { about in
            VStack(alignment: .leading, spacing: 28) {
                if let latest = about.latest {
                    section("Releases", about.releases.formatted(), .releases) {
                        Button { store.open(.release(repo.id, latest.id)) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: "tag").font(.system(size: 11)).foregroundStyle(Palette.lichen).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(latest.name).font(.body13).foregroundStyle(Palette.mist).lineLimit(1)
                                    HStack(spacing: 6) {
                                        if let note = latest.note { Text(note).foregroundStyle(latest.color) }
                                        if let date = latest.date { Text(Format.ago(date)).foregroundStyle(Palette.lichen) }
                                    }
                                    .font(.small)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                        }
                        .buttonStyle(Press())
                    }
                }
                if !about.contributors.isEmpty {
                    section("Contributors", about.contributors.count.formatted() + (about.hasMoreContributors ? "+" : ""), .people) {
                        faces(about.contributors.map { ($0.person, "\($0.id), \($0.commits.formatted()) commit\($0.commits == 1 ? "" : "s")") }) { store.open(.contributor(repo.id, $0.login)) }
                    }
                }
                if let members = about.members {
                    section("Collaborators", members.count > 1 ? members.count.formatted() : "", .people, access: true) {
                        if members.count > 1 { faces(members.map { ($0.person, "\($0.id), \($0.role)") }) { _ in show(.people, access: true) } } else { Text("Only you").font(.small).foregroundStyle(Palette.lichen) }
                    }
                }
                if !about.languages.isEmpty {
                    VStack(alignment: .leading, spacing: 11) {
                        Text("Languages").font(.strong13).foregroundStyle(Palette.mist)
                        // A long name needs the whole width.
                        LanguageBar(parts: about.languages, columns: about.languages.contains { ($0.name?.count ?? 0) > 11 } ? 1 : 2)
                    }
                }
            }
        }
        .frame(width: Self.width, alignment: .topLeading)
    }

    private func show(_ goal: RepoTab, access half: Bool = false) { access = half; withAnimation(.snappy(duration: 0.28)) { tab = goal } }
    private func section(_ title: String, _ count: String, _ goal: RepoTab, access half: Bool = false, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Button { show(goal, access: half) } label: {
                HStack(spacing: 6) { Text(title).font(.strong13).foregroundStyle(Palette.mist); Text(count).font(.small).foregroundStyle(Palette.lichen).monospacedDigit() }.contentShape(.rect)
            }
            .buttonStyle(Press()).help("Show all")
            content()
        }
    }
    /// Two rows at most.
    private func faces(_ people: [(person: Person, help: String)], open: @escaping (Person) -> Void) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 6), count: 7), alignment: .leading, spacing: 6) {
            ForEach(people.prefix(14), id: \.person.login) { one in
                Button { open(one.person) } label: { Avatar(person: one.person, size: 26) }.buttonStyle(Press()).help(one.help).accessibilityLabel(one.help)
            }
        }
    }
}
