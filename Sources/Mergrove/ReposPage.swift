import SwiftUI

struct ReposPage: View {
    @Environment(Store.self) private var store
    /// Other people's repositories instead of your own.
    var shared = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                if shared {
                    ForEach(store.sharedGroups, id: \.owner) { group in
                        if group.owner != store.sharedGroups.first?.owner { Line().padding(.horizontal, 12).padding(.vertical, 16) }
                        HStack(spacing: 10) {
                            Avatar(person: Person(login: group.owner, avatar: group.repos.first?.ownerPicture), size: 20)
                            Text(group.owner).font(.heading).foregroundStyle(Palette.lichen)
                        }
                        .padding(.leading, 12).padding(.bottom, 5)
                        ForEach(group.repos) { RepoRow(repo: $0) }
                    }
                } else { ForEach(store.list) { RepoRow(repo: $0) } }
                if shared ? store.sharedGroups.isEmpty : store.list.isEmpty {
                    Empty(text: store.search.isEmpty ? (shared ? "Repositories other people share with you show up here" : "You have no repositories yet") : "Nothing matches “\(store.search)”")
                }
            }
            .frame(maxWidth: 980).frame(maxWidth: .infinity).padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 24)
        }
    }
}

struct RepoRow: View {
    @Environment(Store.self) private var store
    let repo: Repo
    /// On Home, where nothing above it says whose it is and the names line up with the other lists.
    var amongOthers = false
    private var detail: String {
        let about = repo.about ?? ""
        return store.original(of: repo).map { "\(repo.owner)'s fork of your \($0.repoName)" } ?? about
    }
    private var name: Text {
        amongOthers && store.kind(repo.id) != .yours ? Text("\(Text(repo.owner + "/").foregroundStyle(Palette.lichen))\(repo.name)") : Text(repo.name)
    }
    var body: some View {
        HStack(spacing: 2) {
            Row(height: 52) { store.open(.repo(repo.id)) } content: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Bullet(id: repo.id, width: amongOthers ? 18 : 20).foregroundStyle(Palette.lichen).padding(.trailing, 4)
                        name.font(.strong13).foregroundStyle(Palette.mist).lineLimit(1).truncationMode(.middle)
                        if repo.isPrivate { Image(systemName: "lock.fill").font(.system(size: 8.5)).foregroundStyle(Palette.lichen).accessibilityLabel("Private") }
                        if let parent = repo.parent, store.original(of: repo) == nil { ForkGlyph(size: 11).foregroundStyle(Palette.lichen).help("Fork of \(parent)") }
                    }
                    if !detail.isEmpty { Text(detail).font(.small).foregroundStyle(Palette.lichen).lineLimit(1).padding(.leading, amongOthers ? 28 : 30) }
                }
                Spacer(minLength: 16)
                Text(repo.language ?? "").font(.small).foregroundStyle(Palette.lichen).lineLimit(1).fixedSize()
                Text(repo.pushed.map { Format.ago($0) } ?? "").font(.small).foregroundStyle(Palette.lichen).frame(width: 90, alignment: .trailing)
            }
            PinButton(id: repo.id, pinned: store.isPinned(repo.id))
        }
    }
}
