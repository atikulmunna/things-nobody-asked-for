import SwiftUI

/// The small mark in front of a repository. Its shape says whose it is, its color what kind.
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
        .foregroundStyle(Self.color(id, in: store)).frame(width: width, height: 16).contentShape(.rect).help(meaning).accessibilityElement().accessibilityLabel(meaning)
    }
    /// Teal for public, amber for private, blue for shared with you, and pink for a fork, no matter whose. Grey for what is in none of your lists.
    static func color(_ id: String, in store: Store) -> Color {
        let repo = store.repos[id]
        if repo?.parent != nil { return Palette.pink }
        if store.kind(id) == .yours { return repo.map { $0.isPrivate ? Palette.amber : Palette.teal } ?? Palette.lichen }
        return store.sharedOrder.contains(id) ? Palette.blue : Palette.lichen
    }
    private var meaning: String {
        let repo = store.repos[id], fork = repo?.parent.map { "fork of \($0)" }
        return switch store.kind(id) {
        case .yours: "Your \(repo.map { $0.isPrivate ? "private " : "public " } ?? "")\(fork ?? "repository")"
        case .theirs: store.sharedOrder.contains(id) ? "Shared with you\(fork.map { ", a \($0)" } ?? "")" : "Someone else's repository"
        case .copy: "Someone's copy of your repository"
        }
    }
}

/// What stands behind a repository's name: whether an organization owns it, and whether it's private.
struct RepoMarks: View {
    @Environment(Store.self) private var store
    let repo: Repo
    var size: CGFloat = 8.5
    var body: some View {
        if store.isOrganization(repo.owner) {
            Image(systemName: "building.2.fill").font(.system(size: size)).foregroundStyle(Palette.lichen).help("\(repo.owner) is an organization").accessibilityLabel("Organization")
        }
        if repo.isPrivate { Image(systemName: "lock.fill").font(.system(size: size)).foregroundStyle(Palette.lichen).accessibilityLabel("Private") }
    }
}

/// How many people starred it. Nothing where nobody has.
struct Stars: View {
    let repo: Repo
    var size: CGFloat = 9.5
    var body: some View {
        if repo.stars > 0 {
            HStack(spacing: 3) { Image(systemName: "star").font(.system(size: size, weight: .medium)); Text(repo.stars, format: .number.notation(.compactName)).font(.small).monospacedDigit() }
                .foregroundStyle(Palette.lichen).fixedSize().help("\(repo.stars.formatted()) star\(repo.stars == 1 ? "" : "s")")
                .accessibilityElement().accessibilityLabel("\(repo.stars.formatted()) star\(repo.stars == 1 ? "" : "s")")
        }
    }
}
