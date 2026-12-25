import SwiftUI

enum RepoFilter: Hashable, CaseIterable {
    case all, hidden, forked
    func fits(_ repo: Repo) -> Bool {
        switch self {
        case .all: true
        case .hidden: repo.isPrivate
        case .forked: repo.parent != nil
        }
    }
    func title(_ count: Int) -> String { "\(self == .all ? "All" : self == .hidden ? "Private" : "Forked") \(count.formatted())" }
    var none: String {
        switch self {
        case .all: "You have no repositories yet"
        case .hidden: "None of your repositories is private"
        case .forked: "None of your repositories is a fork"
        }
    }
}

struct ReposPage: View {
    @Environment(Store.self) private var store
    @State private var filter = RepoFilter.all
    @State private var roomy = true
    /// Other people's repositories instead of your own.
    var shared = false

    var body: some View {
        let all = shared ? [] : store.list, own = all.filter(filter.fits)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                // The numbers follow the search, so you see where the matches are.
                if !shared, !store.order.isEmpty {
                    Tabs(items: RepoFilter.allCases.map { kind in (kind, kind.title(all.count(where: kind.fits))) }, selection: $filter).padding(.leading, 12).padding(.bottom, 10)
                }
                if shared {
                    ForEach(store.sharedGroups, id: \.owner) { group in
                        if group.owner != store.sharedGroups.first?.owner { Line().padding(.horizontal, 12).padding(.vertical, 16) }
                        HStack(spacing: 10) {
                            Avatar(person: Person(login: group.owner, avatar: group.repos.first?.ownerPicture), size: 20)
                            Text(group.owner).font(.heading).foregroundStyle(Palette.lichen)
                        }
                        .padding(.leading, 12).padding(.bottom, 5).contentShape(.rect)
                        .contextMenu {
                            // Some teams share a normal account, which GitHub doesn't call an organization.
                            if group.repos.first?.ownerIsOrganization == false {
                                Button(store.organizations.contains(group.owner) ? "Not an Organization" : "Mark as Organization") { store.markOrganization(group.owner) }
                            }
                        }
                        ForEach(group.repos) { RepoRow(repo: $0, showsPart: true, roomy: roomy) }
                    }
                } else { ForEach(own) { RepoRow(repo: $0) } }
                if !store.reposLoaded { ProgressView().controlSize(.small).padding(.top, 40).frame(maxWidth: .infinity) }
                else if shared ? store.sharedGroups.isEmpty : own.isEmpty {
                    Empty(text: store.search.isEmpty ? (shared ? "Repositories other people share with you show up here" : filter.none) : "Nothing matches “\(store.search)”\(filter == .all ? "" : filter == .hidden ? " among the private ones" : " among the forks")")
                }
            }
            .frame(maxWidth: 980).frame(maxWidth: .infinity).padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 24)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 960 } action: { roomy = $0 }
    }
}

struct RepoRow: View {
    @Environment(Store.self) private var store
    let repo: Repo
    /// On Home, where nothing above it says whose it is and the names line up with the other lists.
    var amongOthers = false
    /// Your commits, pull requests and lines there, with small bars where there is room.
    var showsPart = false, roomy = true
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
                        Bullet(id: repo.id, width: amongOthers ? 18 : 20).padding(.trailing, 4)
                        name.font(.strong13).foregroundStyle(Palette.mist).lineLimit(1).truncationMode(.middle)
                        RepoMarks(repo: repo)
                        if let parent = repo.parent, store.original(of: repo) == nil { ForkGlyph(size: 11).foregroundStyle(Palette.lichen).help("Fork of \(parent)") }
                        Stars(repo: repo).padding(.leading, 3)
                    }
                    if !detail.isEmpty { Text(detail).font(.small).foregroundStyle(Palette.lichen).lineLimit(1).padding(.leading, amongOthers ? 28 : 30) }
                }
                Spacer(minLength: 16)
                if showsPart {
                    Loaded("part/\(repo.id)", every: \.pause, quiet: true) { try await store.part(repo.id) } content: { ContributionCells(part: $0, roomy: roomy) }
                        .frame(width: ContributionCells.width(roomy: roomy))
                }
                // As wide on every row there, so that the numbers line up.
                Text(repo.language ?? "").font(.small).foregroundStyle(Palette.lichen).lineLimit(1).fixedSize().frame(width: showsPart ? 108 : nil, alignment: .trailing)
                Text(repo.pushed.map { Format.ago($0) } ?? "").font(.small).foregroundStyle(Palette.lichen).frame(width: 90, alignment: .trailing)
            }
            PinButton(id: repo.id, pinned: store.isPinned(repo.id))
        }
    }
}
