import SwiftUI

/// True black, phthalo green, and one warm tone kept for failures.
enum Palette {
    static let black = Color.black
    /// Cards and panels: black with a breath of phthalo in it.
    static let surface = Color(hex: 0x0E1D16)
    static let raised = Color(hex: 0x0F2019)
    /// Failure on a colored card, written on white.
    static let alarm = Color(hex: 0xB3261E)
    /// Selection, and anything under way.
    static let phthalo = Color(hex: 0x15503A)
    static let undertone = Color(hex: 0x4FD39F)
    static let mist = Color(hex: 0xF3F8F5)
    static let lichen = Color(hex: 0xA6BBB0)
    static let line = Color(hex: 0x24382E)
    /// Lines between the parts of a page.
    static let rule = Color(hex: 0x33503F)
    static let oxide = Color(hex: 0xFF8A75)
    static let oxideDeep = Color(hex: 0x32160F)
}

extension Color {
    /// In the wide gamut Mac screens have, where greens are noticeably richer.
    init(hex: UInt32) {
        self.init(.displayP3, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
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

/// Sets the parts of a page apart, thinning out towards the end instead of stopping dead.
struct Line: View {
    var vertical = false
    /// Where light falls on it, from 0 to 1. For the main lines of a page: under its title and between its columns.
    var light: CGFloat?
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Rectangle().fill(LinearGradient(stops: stops, startPoint: vertical ? .top : .leading, endPoint: vertical ? .bottom : .trailing))
            .mask { Rectangle().scaleEffect(x: vertical || shown ? 1 : 0, y: !vertical || shown ? 1 : 0, anchor: UnitPoint(x: vertical ? 0.5 : light ?? 0, y: vertical ? light ?? 0 : 0.5)) }
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            .background(alignment: .top) { if light != nil { glow.opacity(shown ? 1 : 0) } }
            .allowsHitTesting(false).accessibilityHidden(true)
            .onAppear { withAnimation(reduceMotion ? nil : .smooth(duration: 0.7)) { drawn = true } }
    }
    private var shown: Bool { light == nil || drawn }
    private var stops: [Gradient.Stop] {
        guard let light else { return [.init(color: Palette.rule, location: 0), .init(color: Palette.rule, location: 0.5), .init(color: Palette.rule.opacity(0.15), location: 1)] }
        let bright = Palette.undertone.mix(with: Palette.rule, by: 0.25)
        return [.init(color: Palette.rule.opacity(light < 0.1 ? 1 : 0.1), location: 0), .init(color: bright, location: light),
                .init(color: Palette.rule, location: min(light + 0.35, 0.9)), .init(color: Palette.rule.opacity(0.1), location: 1)]
    }
    /// The light spills over a little onto what is below or beside it.
    @ViewBuilder private var glow: some View {
        let green = Palette.undertone.opacity(0.13)
        if vertical { EllipticalGradient(colors: [green, .clear], center: .top, endRadiusFraction: 0.5).frame(width: 90, height: 150) }
        else { EllipticalGradient(colors: [green, .clear], center: UnitPoint(x: light ?? 0, y: 0), endRadiusFraction: 0.42).frame(height: 44) }
    }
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
        HStack(spacing: 2) {
            ForEach(items, id: \.tag) { item in
                let chosen = item.tag == selection
                Button { withAnimation(.snappy(duration: 0.28)) { selection = item.tag } } label: {
                    HStack(spacing: 6) {
                        if let icon = item.icon { icon.view }
                        Text(item.title).font(.strong13).monospacedDigit().lineLimit(1).contentTransition(.numericText())
                    }
                        .foregroundStyle(chosen ? Palette.mist : Palette.lichen)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background { if chosen { Capsule().fill(Palette.phthalo).matchedGeometryEffect(id: "pill", in: space) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(.leading, -12)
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
                .background(selected ? Palette.phthalo : hovering ? Palette.surface : .clear, in: .rect(cornerRadius: 10))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}
