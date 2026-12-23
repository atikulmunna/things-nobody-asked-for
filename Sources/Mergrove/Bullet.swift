import SwiftUI

/// The small mark in front of a repository says whose it is.
struct Bullet: View {
    /// A dot for yours, a ring for other people's, and a fork for their copies of yours.
    enum Kind { case yours, theirs, copy }
    @Environment(Store.self) private var store
    let id: String
    /// Room for it, so that names line up with what is above and below.
    var width: CGFloat = 20

    var body: some View {
        Group {
            switch store.kind(id) {
            case .yours: Circle().frame(width: 7, height: 7)
            case .theirs: Circle().strokeBorder(lineWidth: 1.5).frame(width: 8, height: 8)
            case .copy: ForkGlyph(size: 13)
            }
        }
        .frame(width: width, height: 16).contentShape(.rect).help(meaning).accessibilityElement().accessibilityLabel(meaning)
    }
    private var meaning: String {
        switch store.kind(id) {
        case .yours: "Your repository"
        case .theirs: store.sharedOrder.contains(id) ? "Shared with you" : "Someone else's repository"
        case .copy: "Someone's copy of your repository"
        }
    }
}
