import SwiftUI

/// Notifications on the left, the unread ones first, and the one you picked on the right.
struct InboxPage: View {
    @Environment(Store.self) private var store
    @FocusState private var focused: Bool
    @State private var asksToMarkAll = false
    @State private var loadsOlder = false

    var body: some View {
        if store.inbox.isEmpty { Empty(text: store.listsLoaded ? "All caught up" : "Loading").frame(maxHeight: .infinity, alignment: .top) } else {
            HStack(spacing: 0) {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            unread
                            read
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
                if store.selected == nil { store.selected = (store.inboxGroups.first?.items ?? store.readItems).first?.id }
            }
        }
    }

    @ViewBuilder private var unread: some View {
        let groups = store.inboxGroups
        if store.search.isEmpty || !groups.isEmpty {
            HStack(spacing: 8) {
                Text("Unread").font(.strong13).foregroundStyle(Palette.mist)
                if !store.unread.isEmpty { Text("\(store.unread.count)\(store.inboxIsFull ? "+" : "")").font(.small).foregroundStyle(Palette.lichen).monospacedDigit() }
                Spacer(minLength: 8)
                if !store.unread.isEmpty, store.search.isEmpty { Button("Mark all as read") { asksToMarkAll = true }.buttonStyle(Solid()) }
            }
            .frame(height: 28).padding(.leading, 12)
        }
        if groups.isEmpty, store.search.isEmpty { Text("All caught up").font(.body13).foregroundStyle(Palette.lichen).padding(.leading, 12) }
        ForEach(groups, id: \.repo) { group in
            VStack(alignment: .leading, spacing: 1) {
                if group.repo != groups.first?.repo { Line().padding(.bottom, 16) }
                HStack(spacing: 10) {
                    Bullet(id: group.repo, width: 18)
                    Text(group.repo.repoName).font(.heading).foregroundStyle(Palette.lichen)
                }
                .padding(.leading, 12).padding(.bottom, 4)
                ForEach(group.items) { item in
                    Row(selected: store.selected == item.id, height: 52) { store.read(item); focused = true } content: {
                        InboxGlyph(item: item)
                        InboxLines(item: item, detail: Format.ago(item.date))
                        Spacer(minLength: 6)
                        if !store.isRead(item) { Circle().fill(Palette.blue).frame(width: 7, height: 7).accessibilityLabel("Unread") }
                    }
                    .contextMenu {
                        Button("Mark as Read") { store.markRead([item]) }.disabled(store.isRead(item))
                        Button("Mark All from \(group.repo.repoName) as Read") { store.markRead(group.items) }
                    }
                    .id(item.id)
                }
            }
        }
    }

    @ViewBuilder private var read: some View {
        let items = store.readItems
        if !items.isEmpty {
            if store.search.isEmpty || !store.inboxGroups.isEmpty { Line() }
        } else if store.inboxGroups.isEmpty, !store.search.isEmpty { Empty(text: "Nothing matches “\(store.search)”") }
        LazyVStack(alignment: .leading, spacing: 1) {
            if !items.isEmpty { Text("Read").font(.strong13).foregroundStyle(Palette.mist).padding(.leading, 12).padding(.bottom, 4) }
            ForEach(items) { item in
                Row(selected: store.selected == item.id, height: 52) { store.read(item); focused = true } content: {
                    InboxGlyph(item: item)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.body13).foregroundStyle(store.selected == item.id ? Palette.mist : Palette.lichen)
                        HStack(spacing: 8) {
                            Text(item.repo.repoName).layoutPriority(1)
                            Text(item.reason)
                            Spacer(minLength: 0)
                            Text(Format.ago(item.date)).fixedSize()
                        }
                        .font(.small).foregroundStyle(Palette.lichen)
                    }
                    .lineLimit(1)
                }
                .id(item.id)
            }
            if store.inboxHasMore {
                EndRow(title: "Show more", shown: "\(items.count.formatted()) so far", loading: loadsOlder) {
                    loadsOlder = true
                    Task { await store.showOlder(); loadsOlder = false }
                }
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
