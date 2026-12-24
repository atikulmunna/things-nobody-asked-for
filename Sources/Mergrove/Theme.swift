import SwiftUI

/// The colors of Vercel, one of the themes that come with the Ghostty terminal. Color says how something is doing; everything else is a plain grey.
enum Palette {
    /// A step above true black, which is hard on the eyes behind text.
    static let base = Color(hex: 0x101010)
    /// Code, and what the pointer is on.
    static let surface = Color(hex: 0x1A1A1A)
    /// Buttons, and what is selected.
    static let raised = Color(hex: 0x292929)
    static let line = Color(hex: 0x2E2E2E)
    /// The empty part of a ring.
    static let track = Color(hex: 0x454545)
    static let mist = Color(hex: 0xFAFAFA)
    static let lichen = Color(hex: 0xA8A8A8)
    /// Under way, unread, or a link.
    static let blue = Color(hex: 0x49AEFF)
    /// Open, passed, approved, added.
    static let green = Color(hex: 0x3CC45A)
    static let merged = Color(hex: 0x7FA38C)
    /// Waiting for you.
    static let amber = Color(hex: 0xFFAE00)
    /// Failed, turned down, removed. The theme's own red is too dark for small text and its light one is pink, so this is between them.
    static let red = Color(hex: 0xFF6166)
    /// The main button of a page, and selected text.
    static let deep = Color(hex: 0x005BE7)
    static let onDeep = Color(hex: 0xFAFAFA)
    /// Behind the lines of a diff.
    static let added = Color(hex: 0x0F2A17)
    static let removed = Color(hex: 0x38161A)
}

extension Color {
    /// In the standard range, so a color looks the same here as in Ghostty, on GitHub and in diagrams.
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// SF Pro in two weights. Size and tone carry the hierarchy, not boldness.
extension Font {
    static let pageTitle = Font.system(size: 21, weight: .medium)
    static let heading = Font.system(size: 14, weight: .medium)
    static let body13 = Font.system(size: 13)
    static let strong13 = Font.system(size: 13, weight: .medium)
    static let small = Font.system(size: 12)
    static let mono = Font.system(size: 12, design: .monospaced)
}

/// Sets the parts of a page apart.
struct Line: View {
    var vertical = false
    var body: some View { Rectangle().fill(Palette.line).frame(width: vertical ? 1 : nil, height: vertical ? nil : 1).allowsHitTesting(false).accessibilityHidden(true) }
}

/// GitHub's mark for a fork.
struct ForkGlyph: View {
    var size: CGFloat = 12
    var body: some View {
        Path { p in
            p.addEllipse(in: CGRect(x: 1.2, y: 0.8, width: 3.4, height: 3.4))
            p.addEllipse(in: CGRect(x: 9.4, y: 0.8, width: 3.4, height: 3.4))
            p.addEllipse(in: CGRect(x: 5.3, y: 9.8, width: 3.4, height: 3.4))
            p.move(to: CGPoint(x: 2.9, y: 4.2)); p.addLine(to: CGPoint(x: 2.9, y: 5.2))
            p.addQuadCurve(to: CGPoint(x: 4.7, y: 7), control: CGPoint(x: 2.9, y: 7))
            p.addLine(to: CGPoint(x: 9.3, y: 7))
            p.addQuadCurve(to: CGPoint(x: 11.1, y: 5.2), control: CGPoint(x: 11.1, y: 7)); p.addLine(to: CGPoint(x: 11.1, y: 4.2))
            p.move(to: CGPoint(x: 7, y: 7)); p.addLine(to: CGPoint(x: 7, y: 9.8))
        }
        .applying(CGAffineTransform(scaleX: size / 14, y: size / 14))
        .stroke(style: StrokeStyle(lineWidth: max(1, size / 11), lineCap: .round, lineJoin: .round))
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// GitHub's pull request mark; the SF Symbols arrow is hard to read at this size.
struct PullRequestGlyph: View {
    var body: some View {
        Path { p in
            p.addEllipse(in: CGRect(x: 1, y: 1, width: 3.6, height: 3.6))
            p.move(to: CGPoint(x: 2.8, y: 4.6)); p.addLine(to: CGPoint(x: 2.8, y: 9.4))
            p.addEllipse(in: CGRect(x: 1, y: 9.4, width: 3.6, height: 3.6))
            p.addEllipse(in: CGRect(x: 9.4, y: 9.4, width: 3.6, height: 3.6))
            p.move(to: CGPoint(x: 11.2, y: 9.4)); p.addLine(to: CGPoint(x: 11.2, y: 5))
            p.addQuadCurve(to: CGPoint(x: 9, y: 2.8), control: CGPoint(x: 11.2, y: 2.8))
            p.addLine(to: CGPoint(x: 6.8, y: 2.8))
            p.move(to: CGPoint(x: 8.6, y: 0.9)); p.addLine(to: CGPoint(x: 6.7, y: 2.8)); p.addLine(to: CGPoint(x: 8.6, y: 4.7))
        }
        .stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
        .frame(width: 14, height: 14)
        .accessibilityHidden(true)
    }
}

/// GitHub's mark for a merge: one line running into another.
struct MergeGlyph: View {
    var body: some View {
        Path { p in
            p.addEllipse(in: CGRect(x: 1.6, y: 1, width: 3.6, height: 3.6))
            p.addEllipse(in: CGRect(x: 1.6, y: 9.4, width: 3.6, height: 3.6))
            p.addEllipse(in: CGRect(x: 9.2, y: 6, width: 3.6, height: 3.6))
            p.move(to: CGPoint(x: 3.4, y: 4.6)); p.addLine(to: CGPoint(x: 3.4, y: 9.4))
            p.move(to: CGPoint(x: 3.4, y: 4.6)); p.addQuadCurve(to: CGPoint(x: 9.2, y: 7.8), control: CGPoint(x: 4.2, y: 7.8))
        }
        .stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
        .frame(width: 14, height: 14).accessibilityHidden(true)
    }
}

/// GitHub's mark for a commit: a dot on a line.
struct CommitGlyph: View {
    var body: some View {
        Path { p in
            p.addEllipse(in: CGRect(x: 4.2, y: 4.2, width: 5.6, height: 5.6))
            p.move(to: CGPoint(x: 0.8, y: 7)); p.addLine(to: CGPoint(x: 4.2, y: 7))
            p.move(to: CGPoint(x: 9.8, y: 7)); p.addLine(to: CGPoint(x: 13.2, y: 7))
        }
        .stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
        .frame(width: 14, height: 14).accessibilityHidden(true)
    }
}

/// GitHub's mark for changed files: a page with a plus and a minus.
struct ChangesGlyph: View {
    var body: some View {
        Path { p in
            p.addRoundedRect(in: CGRect(x: 2, y: 0.8, width: 10, height: 12.4), cornerSize: CGSize(width: 1.8, height: 1.8))
            p.move(to: CGPoint(x: 5, y: 5)); p.addLine(to: CGPoint(x: 9, y: 5))
            p.move(to: CGPoint(x: 7, y: 3)); p.addLine(to: CGPoint(x: 7, y: 7))
            p.move(to: CGPoint(x: 5, y: 10)); p.addLine(to: CGPoint(x: 9, y: 10))
        }
        .stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
        .frame(width: 14, height: 14).accessibilityHidden(true)
    }
}

/// The small picture in front of a tab's name, the same ones GitHub uses.
enum TabIcon {
    case readme, pulls, issues, runs, code, talk, commits, changes, checks
    @MainActor @ViewBuilder var view: some View {
        switch self {
        case .pulls: PullRequestGlyph()
        case .commits: CommitGlyph()
        case .changes: ChangesGlyph()
        default: Image(systemName: symbol).font(.system(size: self == .talk ? 10 : 11.5, weight: .medium)).frame(minWidth: 14).accessibilityHidden(true)
        }
    }
    var symbol: String {
        switch self {
        case .readme: "book"
        case .issues: "smallcircle.filled.circle"
        case .runs: "play.circle"
        case .code: "chevron.left.chevron.right"
        case .talk: "bubble.left.and.bubble.right"
        case .checks: "checklist"
        case .pulls, .commits, .changes: ""
        }
    }
}

/// Tabs with a pill that slides to the chosen one.
struct Tabs<Tag: Hashable>: View {
    let items: [(tag: Tag, title: String, icon: TabIcon?)]
    @Binding var selection: Tag
    @Namespace private var space

    init(items: [(Tag, String, TabIcon)], selection: Binding<Tag>) { self.items = items.map { ($0, $1, $2) }; _selection = selection }
    init(items: [(Tag, String)], selection: Binding<Tag>) { self.items = items.map { ($0, $1, nil) }; _selection = selection }

    var body: some View {
        // Without room for every name, only the open tab keeps its own. A cut-off name says less than an icon.
        ViewThatFits(in: .horizontal) { row(named: true); row(named: false) }.padding(.leading, -12)
    }

    private func row(named: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.tag) { item in
                let chosen = item.tag == selection, named = named || chosen || item.icon == nil
                Button { withAnimation(.snappy(duration: 0.28)) { selection = item.tag } } label: {
                    HStack(spacing: 6) {
                        if let icon = item.icon { icon.view }
                        if named { Text(item.title).font(.strong13).monospacedDigit().lineLimit(1).contentTransition(.numericText()) }
                    }
                        .foregroundStyle(chosen ? Palette.mist : Palette.lichen)
                        .padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 28)
                        .background { if chosen { Capsule().fill(Palette.raised).matchedGeometryEffect(id: "pill", in: space) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain).help(named ? "" : item.title).accessibilityLabel(item.title)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }
}

/// A full-width row that lights up under the pointer.
struct Row<Content: View>: View {
    @State private var hovering = false
    var selected = false
    var height: CGFloat? = 40
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) { content }
                .font(.body13).padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
                .background(selected ? Palette.raised : hovering ? Palette.surface : .clear, in: .rect(cornerRadius: 10))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}
