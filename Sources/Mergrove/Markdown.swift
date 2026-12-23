import SwiftUI

/// Turns GitHub-flavoured Markdown into native views. Foundation does the parsing; this groups its output into blocks.
enum Markdown {
    struct Item: Identifiable { let id: Int; let block: Block; let quoted: Bool }
    enum Block {
        case text(AttributedString)
        case heading(Int, AttributedString)
        case item(depth: Int, marker: String, AttributedString)
        case code(String, language: String?)
        case diagram(String)
        case table([[AttributedString]])
        case image(URL, alt: String)
        case rule
    }

    @MainActor private static var cache: [String: [Item]] = [:]

    /// Comments keep single line breaks, the way GitHub shows them; README files don't.
    @MainActor static func items(_ source: String, repo: String, folder: String = "", breaks: Bool) -> [Item] {
        let key = "\(repo)\(folder)\(breaks)\(source)"
        if let known = cache[key] { return known }
        if cache.count > 300 { cache.removeAll() }
        let made = blocks(tidy(source, breaks: breaks), repo: repo, folder: folder)
        cache[key] = made
        return made
    }

    static func blocks(_ source: String, repo: String, folder: String = "") -> [Item] {
        guard let parsed = try? AttributedString(markdown: source, options: .init(allowsExtendedAttributes: true, interpretedSyntax: .full)) else {
            return [Item(id: 0, block: .text(AttributedString(source)), quoted: false)]
        }
        var items: [Item] = [], marked = Set<Int>(), rows: [[AttributedString]] = [], tableID: Int?, tableQuoted = false
        func add(_ block: Block, _ quoted: Bool) { items.append(Item(id: items.count, block: block, quoted: quoted)) }
        func endTable() { if !rows.isEmpty { add(.table(rows), tableQuoted) }; rows = []; tableID = nil }

        for (intent, range) in parsed.runs[\.presentationIntent] {
            let parts = intent?.components ?? []
            var text = AttributedString(parsed[range])
            text.presentationIntent = nil
            var quoted = false, depth = 0, marker: String?, heading: Int?, code = false, language: String?, mermaid = false, rule = false
            var table: Int?, row = 0, column = 0
            for part in parts {
                switch part.kind {
                case .blockQuote: quoted = true
                case .header(let level): heading = level
                case .codeBlock(let name): code = true; language = name; mermaid = name?.lowercased() == "mermaid"
                case .thematicBreak: rule = true
                case .listItem(let ordinal):
                    if marker == nil {
                        let ordered = parts.first { if case .orderedList = $0.kind { true } else if case .unorderedList = $0.kind { true } else { false } }
                        let numbered = if case .orderedList = ordered?.kind { true } else { false }
                        marker = marked.insert(part.identity).inserted ? (numbered ? "\(ordinal)." : "•") : ""
                    }
                case .orderedList, .unorderedList: depth += 1
                case .table: table = part.identity
                case .tableRow(let index): row = index
                case .tableCell(let index): column = index
                default: break
                }
            }
            if let table {
                if table != tableID { endTable(); tableID = table; tableQuoted = quoted }
                while rows.count <= row { rows.append([]) }
                while rows[row].count <= column { rows[row].append(AttributedString()) }
                rows[row][column].append(link(text, repo, folder))
                continue
            }
            endTable()
            if rule { add(.rule, quoted); continue }
            if code {
                let text = String(text.characters).trimmingCharacters(in: .newlines)
                add(mermaid ? .diagram(text) : .code(text, language: language), quoted)
                continue
            }

            for run in text.runs where run.imageURL != nil {
                if let url = run.imageURL, !isBadge(url) { add(.image(url.host() == nil ? URL(string: Store.escape(resolve(url, folder))) ?? url : url, alt: String(text[run.range].characters)), quoted) }
            }
            for range in text.runs.filter({ $0.imageURL != nil }).map(\.range).reversed() { text.removeSubrange(range) }
            guard !String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            text = link(text, repo, folder)
            if let heading { add(.heading(heading, text), quoted) }
            else if depth > 0 {
                for (box, sign) in [("[ ] ", "☐"), ("[x] ", "☑"), ("[X] ", "☑")] where String(text.characters.prefix(4)) == box {
                    text.removeSubrange(text.startIndex..<text.index(text.startIndex, offsetByCharacters: 4))
                    marker = sign
                }
                add(.item(depth: depth, marker: marker ?? "", text), quoted)
            } else { add(.text(text), quoted) }
        }
        endTable()
        return items
    }

    /// "#12" in prose points at an issue or pull request in the same repository.
    static func link(_ text: AttributedString, _ repo: String, _ folder: String = "") -> AttributedString {
        var text = text
        let plain = String(text.characters)
        for match in plain.matches(of: /(?:^|[\s(])(#(\d{1,7}))\b/) {
            let from = plain.distance(from: plain.startIndex, to: match.output.1.startIndex)
            let start = text.index(text.startIndex, offsetByCharacters: from)
            let range = start..<text.index(start, offsetByCharacters: match.output.1.count)
            let inCode = text[range].runs.contains { $0.link != nil || $0.inlinePresentationIntent?.contains(.code) == true }
            if !inCode { text[range].link = URL(string: "https://github.com/\(repo)/issues/\(match.output.2)") }
        }
        for run in text.runs {
            guard let link = run.link else { continue }
            if link.scheme == nil {
                // A link to another file in the repository opens in the app. One within the page has nowhere to go yet.
                let path = resolve(link, folder)
                guard !path.isEmpty else { text[run.range].link = nil; continue }
                text[run.range].link = URL(string: "https://github.com/\(repo)/blob/HEAD/\(Store.escape(path))")
            }
            text[run.range].foregroundColor = Palette.undertone
        }
        return text
    }

    /// "../a.md" seen from "docs/guide" to "docs/a.md".
    static func resolve(_ link: URL, _ folder: String) -> String {
        let path = link.path(percentEncoded: false)
        guard !path.isEmpty else { return "" }
        var parts = path.hasPrefix("/") ? [] : folder.split(separator: "/").map(String.init)
        for part in path.split(separator: "/") {
            if part == ".." { _ = parts.popLast() } else if part != "." { parts.append(String(part)) }
        }
        return parts.joined(separator: "/")
    }

    /// Status badges repeat what the app already shows, and loading them tells other sites what you're reading.
    static func isBadge(_ url: URL) -> Bool {
        let text = url.absoluteString.lowercased()
        return text.contains("badge") || text.contains("shields.io") || text.contains("/actions/workflows/")
    }

    /// Rewrites the HTML people put in Markdown as Markdown, leaving code alone.
    static func tidy(_ source: String, breaks: Bool) -> String {
        var out: [String] = [], prose: [String] = [], fence: Substring?
        func flush() { if !prose.isEmpty { out.append(clean(prose.joined(separator: "\n"), breaks: breaks)); prose = [] } }
        for line in source.replacing("\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let start = line.drop { $0 == " " }
            if let open = fence {
                out.append(String(line))
                if start.hasPrefix(open), start.allSatisfy({ $0 == open.first || $0 == " " }) { fence = nil }
            } else if start.hasPrefix("```") || start.hasPrefix("~~~") {
                flush(); out.append(String(line)); fence = start.prefix(3)
            } else { prose.append(String(line)) }
        }
        flush()
        return out.joined(separator: "\n")
    }

    private static func clean(_ prose: String, breaks: Bool) -> String {
        var text = prose, spans: [String] = []
        text = text.replacing(/`[^`\n]+`/) { spans.append(String($0.output)); return "\u{E000}\(spans.count - 1)\u{E001}" }
        text = text.replacing(/<!--[\s\S]*?-->/, with: "")
        text = text.replacing(/<img\s[^>]*>/.ignoresCase()) { match in
            let tag = match.output
            guard let source = tag.firstMatch(of: /src\s*=\s*["']([^"']+)["']/.ignoresCase())?.output.1 else { return "" }
            return "![\(tag.firstMatch(of: /alt\s*=\s*["']([^"']*)["']/.ignoresCase())?.output.1 ?? "Image")](\(source))"
        }
        text = text.replacing(/<a\s[^>]*?href\s*=\s*["']([^"']+)["'][^>]*>([\s\S]*?)<\/a>/.ignoresCase()) { match in
            // Rows of buttons lose their boxes here, so the space between them does the separating.
            "[\(match.output.2.trimmingCharacters(in: .whitespacesAndNewlines))](\(match.output.1))" + (match.output.2.contains("![") ? "\u{2003}" : "")
        }
        text = text.replacing(/<h([1-6])[^>]*>([\s\S]*?)<\/h[1-6]>/.ignoresCase()) {
            "\n\n\(String(repeating: "#", count: Int($0.output.1) ?? 1)) \($0.output.2.trimmingCharacters(in: .whitespacesAndNewlines))\n\n"
        }
        text = text.replacing(/<summary[^>]*>([\s\S]*?)<\/summary>/.ignoresCase()) { "\n\n**\($0.output.1.trimmingCharacters(in: .whitespacesAndNewlines))**\n\n" }
        text = text.replacing(/<br\s*\/?>/.ignoresCase(), with: "  \n")
        text = text.replacing(/<\/?(?:b|strong)>/.ignoresCase(), with: "**")
        text = text.replacing(/<\/?[a-zA-Z][a-zA-Z0-9]*(?:\s[^>]*)?\/?>/, with: "")
        if breaks { text = text.replacing(/([^\n])\n(?=[^\n])/) { "\($0.output.1)  \n" } }
        return text.replacing(/\x{E000}(\d+)\x{E001}/) { spans[Int($0.output.1) ?? 0] }
    }
}

struct MarkdownView: View {
    let source: String
    let repo: String
    var folder = ""
    var breaks = true
    /// A README that opens with the repository's name would repeat the page's own title.
    var skipTitle: String?

    private var items: ArraySlice<Markdown.Item> {
        let all = Markdown.items(source, repo: repo, folder: folder, breaks: breaks)
        if let skipTitle, case .heading(1, let text)? = all.first?.block, String(text.characters).caseInsensitiveCompare(skipTitle) == .orderedSame { return all.dropFirst() }
        return all[...]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(items) { item in
                HStack(alignment: .top, spacing: 12) {
                    if item.quoted { Capsule().fill(Palette.line).frame(width: 3) }
                    view(item.block, first: item.id == items.first?.id).opacity(item.quoted ? 0.75 : 1)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 13.5)).lineSpacing(4).foregroundStyle(Palette.mist.opacity(0.92))
        .textSelection(.enabled)
        .frame(maxWidth: 740, alignment: .leading)
    }

    @ViewBuilder private func view(_ block: Markdown.Block, first: Bool) -> some View {
        switch block {
        case .text(let text): Text(text)
        case .heading(let level, let text):
            Text(text).font(.system(size: level == 1 ? 19 : level == 2 ? 16.5 : 14.5, weight: .medium)).foregroundStyle(Palette.mist)
                .padding(.top, first ? 0 : level < 3 ? 12 : 6)
        case .item(let depth, let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Group {
                    // As characters, an empty box is smaller than a ticked one.
                    if marker == "☐" || marker == "☑" { Image(systemName: marker == "☑" ? "checkmark.square" : "square").font(.system(size: 12)).accessibilityLabel(marker == "☑" ? "Done" : "Not done") }
                    else { Text(marker).monospacedDigit() }
                }
                .foregroundStyle(Palette.lichen).frame(minWidth: 16, alignment: .trailing)
                Text(text)
            }
            .padding(.leading, CGFloat(depth - 1) * 22).padding(.vertical, -3)
        case .code(let code, let language): CodeBlock(text: code, language: language)
        case .diagram(let source): DiagramView(source: source)
        case .table(let rows):
            TableView(rows: rows)
        case .image(let url, let alt): RemoteImage(url: url, alt: alt, repo: repo)
        case .rule: Rectangle().fill(Palette.line).frame(height: 1).padding(.vertical, 6)
        }
    }
}

/// A table as wide as its words need. Long cells wrap; one with too many columns scrolls sideways.
private struct TableView: View {
    let rows: [[AttributedString]]
    @State private var width: CGFloat = 640

    var body: some View {
        let columns = rows.map(\.count).max() ?? 0
        ScrollView(.horizontal) {
            TableLayout(columns: columns, width: width) {
                Line()
                ForEach(rows.indices, id: \.self) { r in
                    ForEach(0..<columns, id: \.self) { c in
                        Text(c < rows[r].count ? rows[r][c] : "").fontWeight(r == 0 ? .medium : .regular)
                    }
                }
            }
            .font(.body13)
        }
        .scrollIndicators(.never)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// Rows and columns that measure every cell at the width it really gets. The first view is the line below the titles.
struct TableLayout: Layout {
    let columns: Int, width: CGFloat
    private let gap = CGSize(width: 24, height: 10)

    /// Narrow columns get what they want and the wide ones share the rest, but none gets too narrow to read.
    static func widths(_ ideal: [CGFloat], in space: CGFloat) -> [CGFloat] {
        guard ideal.reduce(0, +) > space else { return ideal }
        var left = space, open = Array(ideal.indices), result = ideal
        while !open.isEmpty {
            let share = left / CGFloat(open.count), small = open.filter { ideal[$0] <= share }
            if small.isEmpty { for i in open { result[i] = max(share, min(ideal[i], 130)) }; break }
            for i in small { left -= ideal[i] }
            open.removeAll { small.contains($0) }
        }
        return result
    }
    private func measure(_ views: Subviews) -> (widths: [CGFloat], heights: [CGFloat]) {
        guard columns > 0 else { return ([], []) }
        let cells = views.dropFirst(), rows = cells.count / columns
        func cell(_ r: Int, _ c: Int) -> LayoutSubview { cells[cells.startIndex + r * columns + c] }
        let ideal = (0..<columns).map { c in (0..<rows).map { cell($0, c).sizeThatFits(.unspecified).width.rounded(.up) }.max() ?? 0 }
        let widths = Self.widths(ideal, in: width - gap.width * CGFloat(columns - 1))
        let heights = (0..<rows).map { r in (0..<columns).map { cell(r, $0).sizeThatFits(ProposedViewSize(width: widths[$0], height: nil)).height }.max() ?? 0 }
        return (widths, heights)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (widths, heights) = measure(subviews)
        return CGSize(width: widths.reduce(0, +) + gap.width * CGFloat(max(0, widths.count - 1)), height: heights.reduce(0, +) + gap.height * CGFloat(heights.count) - 3)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (widths, heights) = measure(subviews)
        var y = bounds.minY, cell = subviews.startIndex + 1
        for (r, height) in heights.enumerated() {
            var x = bounds.minX
            for width in widths {
                subviews[cell].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: height))
                x += width + gap.width; cell += 1
            }
            y += height + gap.height
            if r == 0 { subviews[subviews.startIndex].place(at: CGPoint(x: bounds.minX, y: y - 3), proposal: ProposedViewSize(width: bounds.width, height: 1)); y += gap.height - 3 }
        }
    }
}

/// Pictures in posts. Ones hosted by GitHub load by themselves; for any other site you decide, since loading tells it you're reading.
struct RemoteImage: View {
    @Environment(Store.self) private var store
    let url: URL
    let alt: String
    let repo: String
    @State private var image: NSImage?
    @State private var allowed = false
    @State private var failed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let image {
                Group {
                    if image.isAnimated, !reduceMotion { AnimatedImage(image: image).aspectRatio(image.size, contentMode: .fit) }
                    else { Image(nsImage: image).resizable().scaledToFit() }
                }
                    .frame(maxWidth: min(image.size.width, 740), maxHeight: 460, alignment: .leading)
                    .clipShape(.rect(cornerRadius: 8)).accessibilityLabel(alt)
            } else if failed {
                Link("Picture: \(alt)", destination: url).foregroundStyle(Palette.undertone)
            } else if !trusted, !allowed {
                Button("Show picture from \(url.host() ?? "another site")") { allowed = true }.buttonStyle(.plain).foregroundStyle(Palette.undertone)
            } else {
                RoundedRectangle(cornerRadius: 8).fill(Palette.surface).frame(width: 240, height: 90)
            }
        }
        .task(id: allowed) {
            guard trusted || allowed, image == nil else { return }
            let data = url.host() == nil ? await store.repoFile(repo, url.relativePath) : await Pictures.shared.data(url)
            if let made = data.flatMap(NSImage.init(data:)) { withAnimation { image = made } } else { failed = true }
        }
    }

    private var trusted: Bool {
        guard let host = url.host() else { return true }
        return url.scheme == "https" && (host == "github.com" || host.hasSuffix(".githubusercontent.com"))
    }
}

extension NSImage {
    var isAnimated: Bool { ((representations.first as? NSBitmapImageRep)?.value(forProperty: .frameCount) as? Int ?? 1) > 1 }
}

/// SwiftUI shows only the first frame of a GIF; AppKit plays it.
private struct AnimatedImage: NSViewRepresentable {
    let image: NSImage
    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView(image: image)
        view.animates = true
        view.imageScaling = .scaleProportionallyUpOrDown
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] { view.setContentCompressionResistancePriority(.defaultLow, for: axis); view.setContentHuggingPriority(.defaultLow, for: axis) }
        return view
    }
    func updateNSView(_ view: NSImageView, context: Context) {}
}

/// Loads pictures without cookies, a login or anything written to disk.
actor Pictures {
    static let shared = Pictures()
    private var known: [URL: Data] = [:]
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        return URLSession(configuration: config)
    }()

    func data(_ url: URL) async -> Data? {
        if let data = known[url] { return data }
        guard url.scheme == "https", let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count < 20_000_000 else { return nil }
        if known.count > 150 { known.removeAll() }
        known[url] = data
        return data
    }
}

struct Avatar: View {
    let person: Person?
    var size: CGFloat = 26
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Circle().fill(Palette.phthalo)
            if let image { Image(nsImage: image).resizable().scaledToFill() }
            else { Text((person?.login.first ?? "?").uppercased()).font(.system(size: size * 0.42, weight: .medium)).foregroundStyle(Palette.lichen) }
        }
        .frame(width: size, height: size).clipShape(.circle).accessibilityHidden(true)
        .task(id: person?.avatar) {
            image = nil
            if let url = person?.avatar, let data = await Pictures.shared.data(url) { image = NSImage(data: data) }
        }
    }
}
