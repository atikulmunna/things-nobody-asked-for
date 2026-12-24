import SwiftUI

/// Notifications on the left, the one you picked on the right.
struct InboxPage: View {
    @Environment(Store.self) private var store
    @FocusState private var focused: Bool
    @State private var asksToMarkAll = false

    var body: some View {
        if store.inbox.isEmpty { Empty(text: "All caught up").frame(maxHeight: .infinity, alignment: .top) } else {
            HStack(spacing: 0) {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            if !store.unread.isEmpty, store.search.isEmpty {
                                Button("Mark all as read") { asksToMarkAll = true }.buttonStyle(Solid()).padding(.leading, 6)
                            }
                            ForEach(store.inboxGroups, id: \.repo) { group in
                                VStack(alignment: .leading, spacing: 1) {
                                    if group.repo != store.inboxGroups.first?.repo || (!store.unread.isEmpty && store.search.isEmpty) { Line().padding(.bottom, 16) }
                                    HStack(spacing: 10) {
                                        Bullet(id: group.repo, width: 18).foregroundStyle(Palette.lichen)
                                        Text(group.repo.repoName).font(.heading).foregroundStyle(Palette.lichen)
                                    }
                                    .padding(.leading, 12).padding(.bottom, 4)
                                    ForEach(group.items) { item in
                                        Row(selected: store.selected == item.id, height: 52) { store.read(item); focused = true } content: {
                                            InboxGlyph(item: item)
                                            InboxLines(item: item, detail: Format.ago(item.date), dimmed: store.seen[item.id] != nil && store.selected != item.id)
                                            Spacer(minLength: 6)
                                            if store.seen[item.id] == nil { Circle().fill(Palette.aqua).frame(width: 7, height: 7).accessibilityLabel("Unread") }
                                        }
                                        .contextMenu {
                                            Button("Mark as Read") { store.markRead([item]) }.disabled(store.seen[item.id] != nil)
                                            Button("Mark All from \(group.repo.repoName) as Read") { store.markRead(group.items) }
                                        }
                                        .id(item.id)
                                    }
                                }
                            }
                            if store.inboxGroups.isEmpty { Empty(text: "Nothing matches “\(store.search)”") }
                        }
                        .padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 24)
                    }
                    .focusable().focused($focused).focusEffectDisabled()
                    .onKeyPress(.downArrow) { store.readNext(1); return .handled }
                    .onKeyPress(.upArrow) { store.readNext(-1); return .handled }
                    .onChange(of: store.selected) { if let id = store.selected { withAnimation(.smooth(duration: 0.2)) { scroll.scrollTo(id) } } }
                }
                .frame(width: 350)
                Line(vertical: true).ignoresSafeArea()
                reader.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .confirmationDialog("Mark all notifications as read?", isPresented: $asksToMarkAll, titleVisibility: .visible) {
                Button("Mark All as Read") { Task { await store.markAllRead() } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("This covers every unread notification on GitHub, including older ones that aren't listed here. It can't be undone.") }
            .onAppear {
                focused = true
                // Something to read straight away, without counting it as opened.
                if store.selected == nil { store.selected = store.inboxGroups.first?.items.first?.id }
            }
        }
    }

    @ViewBuilder private var reader: some View {
        if let item = store.inbox.first(where: { $0.id == store.selected }) {
            RouteView(route: item.target).id(item.id).transition(.opacity)
        } else {
            Text("Pick something to read").font(.body13).foregroundStyle(Palette.lichen)
        }
    }
}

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
