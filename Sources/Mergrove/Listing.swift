import SwiftUI

/// The part of a long list that has come in, and how much there is altogether.
struct Listing<Item: Identifiable & Sendable>: Sendable {
    private(set) var items: [Item] = []
    private(set) var total: Int?
    var hasMore = false

    /// Something can move to the next page between two questions and come twice. It is kept once.
    mutating func add(_ page: [Item], total: Int?) {
        let known = Set(items.map(\.id))
        items += page.filter { !known.contains($0.id) }
        self.total = total
    }
    mutating func remove(_ id: Item.ID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items.remove(at: i)
        total = total.map { $0 - 1 }
    }
}

/// Lets a page that opens again ask for as much as it showed before.
protocol Counted { var count: Int { get } }
extension Listing: Counted { var count: Int { items.count } }
extension ThreadDetail: Counted { var count: Int { shownComments } }

/// The end of a list that goes on: how much is shown, and a way to get more.
struct MoreRow<Item: Identifiable & Sendable>: View {
    let list: Listing<Item>
    let loading: Bool
    let more: () -> Void

    var body: some View { EndRow(title: "Show more", shown: shown, loading: loading, action: more) }
    private var shown: String {
        list.total.map { "\(list.count.formatted()) of \($0.formatted())" } ?? "\(list.count.formatted()) so far"
    }
}

/// The last row of a list that isn't all there.
struct EndRow: View {
    let title: String, shown: String
    var symbol = "chevron.down", loading = false
    let action: () -> Void

    var body: some View {
        Row(height: 44) { if !loading { action() } } content: {
            Group { if loading { ProgressView().controlSize(.mini) } else { Image(systemName: symbol).font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.blue) } }
                .frame(width: 18).accessibilityHidden(true)
            Text(title).foregroundStyle(Palette.blue)
            Text(shown).font(.small).foregroundStyle(Palette.lichen).monospacedDigit()
        }
    }
}
