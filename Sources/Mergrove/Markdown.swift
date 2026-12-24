import SwiftUI

/// Turns GitHub-flavoured Markdown into native views. Foundation does the parsing; this groups its output into blocks.
enum Markdown {
    struct Item: Identifiable { let id: Int; let block: Block; let quoted: Bool }
    /// Words and pictures, one below the other.
    typealias Cell = [Piece]
    enum Piece { case text(AttributedString), image(URL, alt: String, size: CGSize, link: URL?) }
    enum Block {
        case text(AttributedString)
        case heading(Int, AttributedString)
        case item(depth: Int, marker: String, AttributedString)
        case code(String, language: String?)
        case diagram(String)
        case table([[Cell]])
        case image(URL, alt: String, size: CGSize, link: URL?)
        case rule
    }

    @MainActor private static var cache: [String: [Item]] = [:]

    /// Comments keep single line breaks, the way GitHub shows them; README files don't.
    @MainActor static func items(_ source: String, repo: String, ref: String = "HEAD", folder: String = "", breaks: Bool) -> [Item] {
        let key = "\(repo) \(ref) \(folder)\(breaks)\(source)"
        if let known = cache[key] { return known }
        if cache.count > 300 { cache.removeAll() }
        let made = blocks(tidy(source, breaks: breaks), repo: repo, ref: ref, folder: folder)
        cache[key] = made
        return made
    }

    static func blocks(_ source: String, repo: String, ref: String = "HEAD", folder: String = "") -> [Item] {
        guard let parsed = try? AttributedString(markdown: source, options: .init(allowsExtendedAttributes: true, interpretedSyntax: .full)) else {
            return [Item(id: 0, block: .text(AttributedString(source)), quoted: false)]
        }
        var items: [Item] = [], marked = Set<Int>(), rows: [[AttributedString]] = [], tableID: Int?, tableQuoted = false
        func add(_ block: Block, _ quoted: Bool) { items.append(Item(id: items.count, block: block, quoted: quoted)) }
        func endTable() { if !rows.isEmpty { add(.table(rows.map { $0.map { cell($0, repo, folder, ref) } }), tableQuoted) }; rows = []; tableID = nil }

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
                rows[row][column].append(text)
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
                if let url = run.imageURL, !isBadge(url) { let (place, size, link) = picture(url, folder); add(.image(place, alt: String(text[run.range].characters), size: size, link: target(link, repo, folder, ref)), quoted) }
            }
            let pictures = text.runs.filter { $0.imageURL != nil }.map(\.range)
            if !pictures.isEmpty { for range in pictures.reversed() { text.removeSubrange(range) }; trim(&text) }
            guard !String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            text = link(text, repo, folder, ref)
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

    private static func cell(_ text: AttributedString, _ repo: String, _ folder: String, _ ref: String) -> Cell {
        var pieces: Cell = [], words = AttributedString()
        func endWords() {
            // `breakCells` left these where the line breaks were.
            for mark in [" \u{E002} ", "\u{E002} ", " \u{E002}", "\u{E002}"] { while let range = words.range(of: mark) { words.replaceSubrange(range, with: AttributedString("\n")) } }
            trim(&words)
            if !words.characters.isEmpty { pieces.append(.text(link(words, repo, folder, ref))) }
            words = AttributedString()
        }
        for run in text.runs {
            guard let url = run.imageURL else { words.append(AttributedString(text[run.range])); continue }
            endWords()
            if !isBadge(url) { let (place, size, link) = picture(url, folder); pieces.append(.image(place, alt: String(text[run.range].characters), size: size, link: target(link, repo, folder, ref))) }
        }
        endWords()
        return pieces
    }
    private static func trim(_ text: inout AttributedString) {
        while text.characters.first?.isWhitespace == true { text.characters.removeFirst() }
        while text.characters.last?.isWhitespace == true { text.characters.removeLast() }
    }
    /// Where a picture is, the size its <img> tag asked for and the link around it, which `clean` hid in the address.
    private static func picture(_ url: URL, _ folder: String) -> (URL, CGSize, link: URL?) {
        var url = url, size = CGSize.zero, link: URL?
        if let wanted = url.fragment()?.wholeMatch(of: /mergrove=(\d+)x(\d+)(?:,(.+))?/), let plain = URL(string: String(url.absoluteString.prefix { $0 != "#" })) {
            url = plain; size = CGSize(width: Double(wanted.output.1) ?? 0, height: Double(wanted.output.2) ?? 0)
            link = wanted.output.3.flatMap { String($0).removingPercentEncoding }.flatMap { URL(string: $0) }
        }
        return (url.host() == nil ? URL(string: GitHubClient.escape(resolve(url, folder))) ?? url : url, size, link)
    }

    /// "#12" in prose points at an issue or pull request in the same repository.
    static func link(_ text: AttributedString, _ repo: String, _ folder: String = "", _ ref: String = "HEAD") -> AttributedString {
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
            text[run.range].link = target(link, repo, folder, ref)
            if text[run.range].link != nil { text[run.range].foregroundColor = Palette.blue }
        }
        return text
    }
    /// A link to another file in the repository opens in the app. One within the page has nowhere to go yet.
    private static func target(_ link: URL?, _ repo: String, _ folder: String, _ ref: String) -> URL? {
        guard let link, link.scheme == nil else { return link }
        let path = resolve(link, folder)
        return path.isEmpty ? nil : URL(string: "https://github.com/\(repo)/blob/\(GitHubClient.escape(ref))/\(GitHubClient.escape(path))")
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
        let text = url.absoluteString.prefix { $0 != "#" }.lowercased()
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

    /// A line break in a table cell can't become a real one, because that would end the row.
    private static func breakCells(_ text: String) -> String {
        guard text.contains(/<\/?br\s*\/?>/.ignoresCase()) else { return text }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init), inTable = false
        for i in lines.indices {
            if inTable { inTable = !lines[i].allSatisfy(\.isWhitespace) }
            else { inTable = i + 1 < lines.count && lines[i].contains("|") && lines[i + 1].contains("|") && lines[i + 1].contains(/^[\s>]*\|?(?:\s*:?-+:?\s*\|)*\s*:?-+:?\s*\|?\s*$/) }
            if inTable { lines[i] = lines[i].replacing(/[ \t]*<\/?br\s*\/?>[ \t]*/.ignoresCase(), with: " \u{E002} ") }
        }
        return lines.joined(separator: "\n")
    }

    private static func clean(_ prose: String, breaks: Bool) -> String {
        var text = prose, spans: [String] = []
        text = text.replacing(/`[^`\n]+`/) { spans.append(String($0.output)); return "\u{E000}\(spans.count - 1)\u{E001}" }
        text = breakCells(text.replacing(/<!--[\s\S]*?-->/, with: ""))
        text = text.replacing(/<img\s[^>]*>/.ignoresCase()) { match in
            let tag = match.output
            guard let source = tag.firstMatch(of: /src\s*=\s*["']([^"']+)["']/.ignoresCase())?.output.1 else { return "" }
            // Sizes in percent say nothing here, so only plain numbers count.
            func number(_ found: Substring?) -> Int { found.flatMap { Int($0) }.map { min($0, 4000) } ?? 0 }
            let width = number(tag.firstMatch(of: /\swidth\s*=\s*["']?(\d+)(?:px)?["'\s\/>]/.ignoresCase())?.output.1)
            let height = number(tag.firstMatch(of: /\sheight\s*=\s*["']?(\d+)(?:px)?["'\s\/>]/.ignoresCase())?.output.1)
            let size = width + height == 0 || source.contains("#") ? "" : "#mergrove=\(width)x\(height)"
            return "![\(tag.firstMatch(of: /alt\s*=\s*["']([^"']*)["']/.ignoresCase())?.output.1 ?? "Image")](\(source)\(size))"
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
        // The parser forgets a picture inside a link, so the picture takes the link along in its address.
        // Badges and pictures from other sites stay links made of words.
        text = text.replacing(/\[((?:\s*!\[[^\]]*\]\([^()\s]+(?:\s+"[^"]*")?\))+)\s*\]\(([^()\s]+)(?:\s+"[^"]*")?\)/) { match in
            let pictures = match.output.1.matches(of: /\]\(([^()\s]+)/).map { URL(string: String($0.output.1)) }
            guard pictures.allSatisfy({ $0.map { !isBadge($0) && RemoteImage.isTrusted($0) } ?? false }),
                  let link = String(match.output.2).addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return String(match.output.0) }
            return String(match.output.1).replacing(/\]\(([^()\s#]+)(#[^()\s]*)?/) { found in
                let size = found.output.2.flatMap { $0.wholeMatch(of: /#mergrove=\d+x\d+/) }.map { String($0.output) } ?? "#mergrove=0x0"
                return "](\(found.output.1)\(size),\(link)"
            }
        }
        if breaks { text = text.replacing(/([^\n])\n(?=[^\n])/) { "\($0.output.1)  \n" } }
        return text.replacing(/\x{E000}(\d+)\x{E001}/) { spans[Int($0.output.1) ?? 0] }
    }
}

struct MarkdownView: View {
    let source: String
    let repo: String
    var ref = "HEAD"
    var folder = ""
    var breaks = true
    /// A README that opens with the repository's name would repeat the page's own title.
    var skipTitle: String?

    private var items: ArraySlice<Markdown.Item> {
        let all = Markdown.items(source, repo: repo, ref: ref, folder: folder, breaks: breaks)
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
            TableView(rows: rows, repo: repo, ref: ref)
        case .image(let url, let alt, let size, let link): RemoteImage(url: url, alt: alt, repo: repo, ref: ref, size: size, link: link)
        case .rule: Rectangle().fill(Palette.line).frame(height: 1).padding(.vertical, 6)
        }
    }
}

/// A table as wide as its words need. Long cells wrap; one with too many columns scrolls sideways.
private struct TableView: View {
    let rows: [[Markdown.Cell]]
    let repo: String, ref: String
    @State private var width: CGFloat = 640

    var body: some View {
        let columns = rows.map(\.count).max() ?? 0
        ScrollView(.horizontal) {
            TableLayout(columns: columns, width: width) {
                Line()
                ForEach(rows.indices, id: \.self) { r in
                    ForEach(0..<columns, id: \.self) { c in
                        cell(c < rows[r].count ? rows[r][c] : []).fontWeight(r == 0 ? .medium : .regular)
                    }
                }
            }
            .font(.body13)
        }
        .scrollIndicators(.never)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
    @ViewBuilder private func cell(_ pieces: Markdown.Cell) -> some View {
        if pieces.count == 1, case .text(let text) = pieces[0] { Text(text) }
        else if pieces.isEmpty { Text("") }
        else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(pieces.indices, id: \.self) { i in
                    switch pieces[i] {
                    case .text(let text): Text(text)
                    case .image(let url, let alt, let size, let link): RemoteImage(url: url, alt: alt, repo: repo, ref: ref, size: size, link: link, inCell: true)
                    }
                }
            }
        }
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
    var ref = "HEAD"
    /// What the page asks for; zero where it doesn't say.
    var size = CGSize.zero
    /// Where a click on it goes, such as a download button's file.
    var link: URL?
    /// A table measures its cells, so a picture in one has a fixed size.
    var inCell = false
    @State private var image: NSImage?
    @State private var allowed = false
    @State private var failed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if let image, let link {
                Button { openURL(link) } label: { picture(image) }.buttonStyle(.plain).pointerStyle(.link).help(link.absoluteString)
            } else if let image {
                picture(image)
            } else if failed {
                Link(link == nil ? "Picture: \(alt)" : alt, destination: link ?? url).foregroundStyle(Palette.blue)
            } else if !trusted, !allowed {
                Button("Show picture from \(url.host() ?? "another site")") { allowed = true }.buttonStyle(.plain).foregroundStyle(Palette.blue)
            } else {
                RoundedRectangle(cornerRadius: 8).fill(Palette.surface)
                    .frame(width: size.width > 0 ? min(size.width, limit.width) : inCell ? 64 : 240, height: size.height > 0 ? min(size.height, limit.height) : inCell ? min(max(size.width, 64), limit.width) : 90)
            }
        }
        .task(id: allowed) {
            guard trusted || allowed, image == nil else { return }
            let data = url.host() == nil ? try? await store.github().file(repo, url.path(percentEncoded: false), ref: ref) : await Pictures.shared.data(url)
            if let made = data.flatMap(NSImage.init(data:)) { withAnimation { image = made } } else { failed = true }
        }
    }

    private func picture(_ image: NSImage) -> some View {
        Group {
            if image.isAnimated, !reduceMotion { AnimatedImage(image: image).aspectRatio(image.size, contentMode: .fit) }
            else { Image(nsImage: image).resizable().scaledToFit() }
        }
        .frame(maxWidth: shown(image.size).width, maxHeight: shown(image.size).height, alignment: .leading)
        .frame(width: inCell ? shown(image.size).width : nil, height: inCell ? shown(image.size).height : nil)
        .clipShape(.rect(cornerRadius: 8)).accessibilityLabel(alt)
    }

    private var limit: CGSize { inCell ? CGSize(width: 240, height: 240) : CGSize(width: 740, height: size == .zero ? 460 : 900) }
    /// The size asked for or the picture's own, in its own proportions and never larger than the limit.
    private func shown(_ own: CGSize) -> CGSize {
        guard own.width > 0, own.height > 0 else { return .zero }
        var scale = size.width > 0 ? size.width / own.width : size.height > 0 ? size.height / own.height : 1
        scale = min(scale, limit.width / own.width, limit.height / own.height)
        return CGSize(width: own.width * scale, height: own.height * scale)
    }
    private var trusted: Bool { Self.isTrusted(url) }
    /// In the repository itself or on GitHub.
    nonisolated static func isTrusted(_ url: URL) -> Bool {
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
            Circle().fill(Palette.raised)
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
