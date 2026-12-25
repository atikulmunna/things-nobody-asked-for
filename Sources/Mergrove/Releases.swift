import SwiftUI

/// A release as a row in a list.
struct ReleaseSummary: Identifiable, Equatable, Sendable {
    enum Kind: Sendable { case usual, latest, early, draft }
    let id: Int, name: String, tag: String
    var kind = Kind.usual
    var date: Date?, author: String?, files = 0

    /// What sets it apart from the others.
    var note: String? { switch kind { case .usual: nil; case .latest: "Latest"; case .early: "Pre-release"; case .draft: "Draft" } }
    var color: Color { switch kind { case .latest: Palette.green; case .early: Palette.amber; case .usual, .draft: Palette.lichen } }
}

extension API {
    struct ReleaseItem: Decodable, Sendable {
        let databaseId: Int?, name: String?, tagName: String, isLatest: Bool, isPrerelease: Bool, isDraft: Bool
        let publishedAt: Date?, createdAt: Date?, author: Actor?, releaseAssets: Total?
        var model: ReleaseSummary? {
            databaseId.map {
                ReleaseSummary(id: $0, name: name?.nonEmpty ?? tagName, tag: tagName, kind: isDraft ? .draft : isPrerelease ? .early : isLatest ? .latest : .usual,
                               date: publishedAt ?? createdAt, author: author?.login, files: releaseAssets?.totalCount ?? 0)
            }
        }
    }
    struct Releases: Decodable, Sendable { struct Body: Decodable, Sendable { let releases: Nodes<ReleaseItem> }; let repository: Body? }
    static let releaseItem = "databaseId name tagName isLatest isPrerelease isDraft publishedAt createdAt author{login} releaseAssets{totalCount}"
    static let releases = """
        query($o:String!,$n:String!,$c:String){repository(owner:$o,name:$n){releases(first:30,after:$c,orderBy:{field:CREATED_AT,direction:DESC})
        {totalCount nodes{\(releaseItem)} pageInfo{hasNextPage endCursor}}}}
        """

    struct Release: Decodable, Sendable {
        struct Asset: Decodable, Sendable { let id: Int, name: String, size: Int, downloadCount: Int }
        let name: String?, tagName: String, body: String?, publishedAt: Date?, author: Actor?
        var assets: [Asset]?
        var files: [Artifact] { (assets ?? []).map { Artifact(id: $0.id, name: $0.name, size: $0.size, expired: false, downloads: $0.downloadCount) } }
    }
}

struct ReleaseRow: View {
    @Environment(Store.self) private var store
    let repo: String, release: ReleaseSummary
    private var detail: String {
        [release.name == release.tag ? nil : release.tag, release.author.map { "by \($0)" }, release.files > 0 ? "\(release.files) file\(release.files == 1 ? "" : "s")" : nil].compactMap(\.self).joined(separator: ", ")
    }
    var body: some View {
        Row(height: 52) { store.open(.release(repo, release.id)) } content: {
            Image(systemName: "tag").font(.system(size: 12)).foregroundStyle(Palette.lichen).frame(width: 20).accessibilityHidden(true)
            TwoLines(title: release.name, detail: detail)
            Spacer(minLength: 12)
            if let note = release.note { Text(note).font(.small).foregroundStyle(release.color) }
            Text(release.date.map { Format.ago($0) } ?? "").font(.small).foregroundStyle(Palette.lichen).frame(width: 96, alignment: .trailing)
        }
    }
}

/// What a release brings, and its files to save on this Mac.
struct ReleasePage: View {
    @Environment(Store.self) private var store
    let repo: String, id: Int
    var body: some View {
        Loaded("release/\(repo)/\(id)") { try await store.github().release(repo, id) } content: { release in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(release.name?.nonEmpty ?? release.tagName).font(.pageTitle).foregroundStyle(Palette.mist).textSelection(.enabled)
                    Text("\(repo.repoName) \(release.tagName)\(release.publishedAt.map { ", released \(Format.ago($0))" } ?? ", not published yet")").font(.small).foregroundStyle(Palette.lichen)
                    Line().padding(.vertical, 10)
                    if let notes = release.body?.nonEmpty { MarkdownView(source: notes, repo: repo) }
                    if !release.files.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Files").font(.strong13).foregroundStyle(Palette.mist).padding(.leading, 12)
                            VStack(spacing: 1) { ForEach(release.files) { ArtifactRow(repo: repo, file: $0) } }
                        }
                        .padding(.horizontal, -12).padding(.top, release.body?.nonEmpty == nil ? 0 : 22)
                    }
                }
                .padding(30).frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
    }
}
