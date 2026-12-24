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
                                            if store.seen[item.id] == nil { Circle().fill(Palette.blue).frame(width: 7, height: 7).accessibilityLabel("Unread") }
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
