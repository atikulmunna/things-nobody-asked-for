import SwiftUI

/// Turns GitHub-flavoured Markdown into native views. Foundation does the parsing; this groups its output into blocks.
enum Markdown {
    struct Item: Identifiable { let id: Int; let block: Block; let quoted: Bool; var centered = false }
    struct Picture {
        let url: URL, alt: String
        /// What the page asks for; zero where it doesn't say.
        var size = CGSize.zero
        /// The part of the page's width it asks for instead.
        var share = 0.0
        /// Where a click on it goes, such as a download button's file.
        var link: URL?
    }
    /// A part that opens with a click on its title.
    struct Fold { let title: AttributedString, level: Int, isOpen: Bool, items: [Item] }
    /// Words and pictures, one below the other.
    typealias Cell = [Piece]
    enum Piece { case text(AttributedString), image(Picture) }
    enum Block {
        case text(AttributedString)
        case heading(Int, AttributedString)
        case item(depth: Int, marker: String, AttributedString)
        case code(String, language: String?)
        case diagram(String)
        /// Without titles the first row is one like the others.
        case table([[Cell]], titled: Bool, centered: Set<Int>)
        /// Side by side as far as there is room.
        case pictures([Picture])
        case fold(Fold)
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
        var items: [Item] = [], marked = Set<Int>(), rows: [[AttributedString]] = [], tableID: Int?, tableQuoted = false, middle = Set<Int>(), centered = false
        // What came before each part that is still open, and that part's title once it's known.
        var folds: [(before: [Item], isOpen: Bool, quoted: Bool, title: AttributedString?, level: Int)] = []
        func add(_ block: Block, _ quoted: Bool) { items.append(Item(id: items.count, block: block, quoted: quoted, centered: centered)) }
        func endFold() {
            guard let fold = folds.popLast() else { return }
            let inside = items
            items = fold.before; centered = false
            add(.fold(Fold(title: fold.title ?? AttributedString("Details"), level: fold.level, isOpen: fold.isOpen, items: inside)), fold.quoted)
        }
        func endTable() {
            if !rows.isEmpty {
                centered = !rows[0].isEmpty && takeMark(&rows[0][0])
                let cells = rows.map { $0.map { cell($0, repo, folder, ref) } }, titled = cells[0].contains { !$0.isEmpty }
                if titled || cells.count > 1 { add(.table(titled ? cells : Array(cells.dropFirst()), titled: titled, centered: middle), tableQuoted) }
            }
            rows = []; tableID = nil
        }

        for (intent, range) in parsed.runs[\.presentationIntent] {
            let parts = intent?.components ?? []
            var text = AttributedString(parsed[range])
            text.presentationIntent = nil
            var quoted = false, depth = 0, marker: String?, heading: Int?, code = false, language: String?, mermaid = false, rule = false
            var table: Int?, aligned = Set<Int>(), row = 0, column = 0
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
                case .table(let columns): table = part.identity; aligned = Set(columns.indices.filter { columns[$0].alignment == .center })
                case .tableRow(let index): row = index
                case .tableCell(let index): column = index
                default: break
                }
            }
            if let table {
                if table != tableID { endTable(); tableID = table; tableQuoted = quoted; middle = aligned }
                while rows.count <= row { rows.append([]) }
                while rows[row].count <= column { rows[row].append(AttributedString()) }
                rows[row][column].append(text)
                continue
            }
            endTable()
            centered = takeMark(&text)
            switch String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines) {
            case "\u{E006}", "\u{E007}": folds.append((items, text.characters.contains("\u{E007}"), quoted, nil, 0)); items = []; continue
            case "\u{E008}": endFold(); continue
            default: break
            }
            if rule { add(.rule, quoted); continue }
            if code {
                let text = String(text.characters).trimmingCharacters(in: .newlines)
                add(mermaid ? .diagram(text) : .code(text, language: language), quoted)
                continue
            }

            let isTitle = takeMark(&text, "\u{E009}")
            var pictures: [Picture] = []
            func endRow() { if !pictures.isEmpty { add(.pictures(pictures), quoted); pictures = [] } }
            for run in text.runs {
                // Words or a line break between two pictures put the second one below.
                guard let url = run.imageURL else { if String(text[run.range].characters).contains(/\S|\n/) { endRow() }; continue }
                if !isBadge(url) { pictures.append(picture(url, String(text[run.range].characters), repo, folder, ref)) }
            }
            endRow()
            let shown = text.runs.filter { $0.imageURL != nil }.map(\.range)
            if !shown.isEmpty { for range in shown.reversed() { text.removeSubrange(range) }; trim(&text) }
            guard !String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            text = link(text, repo, folder, ref)
            if isTitle, !folds.isEmpty { folds[folds.count - 1].title = text; folds[folds.count - 1].level = heading ?? 0; continue }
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
        while !folds.isEmpty { endFold() }
        return items
    }

    /// Whether `center` or `folds` marked this, and the text without the marks.
    private static func takeMark(_ text: inout AttributedString, _ sign: String = "\u{E005}") -> Bool {
        var found = false
        for mark in [sign + " ", sign] { while let range = text.range(of: mark) { text.removeSubrange(range); found = true } }
        return found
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
            if !isBadge(url) { pieces.append(.image(picture(url, String(text[run.range].characters), repo, folder, ref))) }
        }
        endWords()
        return pieces
    }
    private static func trim(_ text: inout AttributedString) {
        while text.characters.first?.isWhitespace == true { text.characters.removeFirst() }
        while text.characters.last?.isWhitespace == true { text.characters.removeLast() }
    }
    /// A picture with what `clean` hid in its address: the size its <img> tag asked for, "p" for percent, and the link around it.
    private static func picture(_ address: URL, _ alt: String, _ repo: String, _ folder: String, _ ref: String) -> Picture {
        var url = address, size = CGSize.zero, share = 0.0, link: URL?
        if let wanted = url.fragment()?.wholeMatch(of: /mergrove=(p?)(\d+)x(\d+)(?:,(.+))?/), let plain = URL(string: String(url.absoluteString.prefix { $0 != "#" })) {
            url = plain
            if wanted.output.1.isEmpty { size = CGSize(width: Double(wanted.output.2) ?? 0, height: Double(wanted.output.3) ?? 0) } else { share = min(Double(wanted.output.2) ?? 0, 100) / 100 }
            link = wanted.output.4.flatMap { String($0).removingPercentEncoding }.flatMap { URL(string: $0) }
        }
        return Picture(url: url.host() == nil ? URL(string: GitHubClient.escape(resolve(url, folder))) ?? url : url, alt: alt, size: size, share: share, link: target(link, repo, folder, ref))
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

    /// Lines inside HTML are often indented. Once their tags are gone they would look like code, so they move to the start.
    /// As in Markdown, HTML begins with a tag at the start of a line and ends at an empty one.
    private static func unindent(_ text: String) -> String {
        guard text.contains("<") else { return text }
        var inside = false
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let words = line.drop { $0 == " " || $0 == "\t" }, indent = line.prefix(line.count - words.count).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            if words.isEmpty { inside = false } else if indent < 4, words.prefixMatch(of: /<\/?[a-zA-Z]/) != nil { inside = true }
            return String(inside && indent >= 4 && words.prefixMatch(of: /(?:[-*+]|\d+[.)])\s/) == nil ? words : line)
        }.joined(separator: "\n")
    }

    /// Puts marks around what a page wants in the middle. One that never ends doesn't count.
    private static func markCentered(_ text: String) -> String {
        guard text.contains(/center/.ignoresCase()) else { return text }
        var open: [(name: String, start: String.Index, centered: Bool)] = [], marks: [(place: String.Index, mark: String)] = []
        for tag in text.matches(of: /<(\/?)(p|div|center|table|h[1-6])(\s[^>]*)?>/.ignoresCase()) {
            let name = tag.output.2.lowercased()
            if tag.output.1.isEmpty {
                open.append((name, tag.range.lowerBound, name == "center" || tag.output.3?.contains(/(?:\salign\s*=\s*["']?|text-align\s*:\s*)center/.ignoresCase()) == true))
            } else if let i = open.lastIndex(where: { $0.name == name }) {
                // What is still open inside ends here too.
                for part in open[i...] where part.centered { marks += [(part.start, "\u{E003}"), (tag.range.lowerBound, "\u{E004}")] }
                open.removeSubrange(i...)
            }
        }
        var out = "", last = text.startIndex
        for (place, mark) in marks.sorted(by: { $0.place < $1.place }) { out += text[last..<place] + mark; last = place }
        return out + text[last...]
    }
    /// Hands the marks on to every line between them, because the parser only keeps what is part of the words.
    private static func center(_ text: String) -> String {
        guard text.contains("\u{E003}") else { return text }
        var depth = 0, inTable = false
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let opened = line.count { $0 == "\u{E003}" }, closed = line.count { $0 == "\u{E004}" }, plain = line.filter { $0 != "\u{E003}" && $0 != "\u{E004}" }
            let centered = depth + opened > 0, words = plain.drop { $0 == " " }, starts = !inTable
            depth = max(0, depth + opened - closed); inTable = words.hasPrefix("|")
            guard centered, !words.isEmpty else { return plain }
            if inTable { return starts ? "|\u{E005} " + words.dropFirst() : plain }
            if let title = words.prefixMatch(of: /#{1,6}\s+/) { return title.output + "\u{E005} " + words[title.range.upperBound...] }
            // Lists, quotes, lines and code stay as they are.
            return plain.hasPrefix("    ") || words.prefixMatch(of: /(?:[-*+>]|\d+[.)])\s/) != nil || words.wholeMatch(of: /[-*_=\s]+/) != nil ? plain : "\u{E005} " + words
        }.joined(separator: "\n")
    }

    /// An HTML table as one in Markdown. That needs titles, so a table without any gets empty ones, which `blocks` drops again.
    private static func pipes(_ table: Substring, _ spans: inout [String]) -> String {
        var rows: [[String]] = [], titled = false
        for row in table.matches(of: /<tr(?:\s[^>]*)?>([\s\S]*?)(?=<tr[\s>]|<\/tr\s*>|$)/.ignoresCase()) {
            var cells: [String] = []
            for cell in row.output.1.matches(of: /<t([dh])(\s[^>]*)?>([\s\S]*?)(?=<t[dh][\s>]|<\/t[dh]\s*>|$)/.ignoresCase()) {
                if rows.isEmpty, cell.output.1.lowercased() == "h" { titled = true }
                let text = cell.output.3.replacing(/<(?:\/?br|\/p|\/div|\/li|\/ul|\/ol|hr)\s*\/?>/.ignoresCase(), with: "\n\n").replacing(/<li(?:\s[^>]*)?>/.ignoresCase(), with: "\n• ")
                    .replacing(/<h[1-6][^>]*>([\s\S]*?)<\/h[1-6]>/.ignoresCase()) { "\n\n<b>\($0.output.1.trimmingCharacters(in: .whitespacesAndNewlines))</b>\n\n" }
                let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
                    let words = line.trimmingCharacters(in: .whitespaces)
                    if words.isEmpty { return "\u{E002}" }
                    if let title = words.wholeMatch(of: /#{1,6}\s+(.+)/) { return "\u{E002} **\(title.output.1)** \u{E002}" }
                    if let item = words.wholeMatch(of: /[-*+]\s+(.+)/) { return "\u{E002} • \(item.output.1)" }
                    return words.hasPrefix("•") ? "\u{E002} \(words)" : words
                }
                for span in cell.output.3.matches(of: /\x{E000}(\d+)\x{E001}/) { if let i = Int(span.output.1) { spans[i] = spans[i].replacing(/\\?\|/, with: "\\|") } }
                cells.append(lines.joined(separator: " ").replacing(/(?:\s*\x{E002}\s*)+/, with: " \u{E002} ").replacing(/\\?\|/, with: "\\|"))
                let span = cell.output.2?.firstMatch(of: /colspan\s*=\s*["']?(\d+)/.ignoresCase()).flatMap { Int($0.output.1) } ?? 1
                cells += Array(repeating: "", count: max(0, min(span, 20) - 1))
            }
            if !cells.isEmpty { rows.append(cells) }
        }
        guard let columns = rows.map(\.count).max() else { return "" }
        if !titled { rows.insert([], at: 0) }
        var lines = rows.map { "| " + ($0 + Array(repeating: "", count: columns - $0.count)).joined(separator: " | ") + " |" }
        lines.insert("|" + String(repeating: "---|", count: columns), at: 1)
        return "\n\n\(lines.joined(separator: "\n"))\n\n"
    }

    /// Puts marks where a part begins that opens with a click, where it ends, and in front of its title.
    private static func folds(_ text: String) -> String {
        guard text.contains(/<\/?(?:details|summary)/.ignoresCase()) else { return text }
        return text.replacing(/<(\/?)details(\s[^>]*)?>|<summary[^>]*>([\s\S]*?)<\/summary>/.ignoresCase()) { tag in
            // Inside a list or a quote it stays there.
            let line = text[..<tag.range.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).last ?? "", start = line.prefix { " \t>".contains($0) }
            var mark = tag.output.1 == "/" ? "\u{E008}" : tag.output.2?.contains(/\sopen\b/.ignoresCase()) == true ? "\u{E007}" : "\u{E006}"
            if let title = tag.output.3 {
                let level = title.firstMatch(of: /<h([1-6])[\s>]/.ignoresCase()).flatMap { Int($0.output.1) } ?? 0
                let words = title.replacing(/<\/?h[1-6][^>]*>|<br\s*\/?>|\s+/.ignoresCase(), with: " ").trimmingCharacters(in: .whitespaces)
                // A row of a table can't hold more than words.
                if start.count < line.count, line.drop(while: { $0 == " " }).hasPrefix("|") { return "**\(words)** \u{E002} " }
                mark = (level > 0 ? String(repeating: "#", count: level) + " " : "") + "\u{E009} " + words
            } else if line.drop(while: { $0 == " " }).hasPrefix("|") { return "" }
            return "\n\(start)\n\(start)\(mark)\n\(start)\n\(start)"
        }
    }

    private static func clean(_ prose: String, breaks: Bool) -> String {
        var text = prose, spans: [String] = []
        text = text.replacing(/`[^`\n]+`/) { spans.append(String($0.output)); return "\u{E000}\(spans.count - 1)\u{E001}" }
        text = markCentered(unindent(breakCells(text.replacing(/<!--[\s\S]*?-->/, with: ""))))
        text = text.replacing(/<img\s[^>]*>/.ignoresCase()) { match in
            let tag = match.output
            guard let source = tag.firstMatch(of: /src\s*=\s*["']([^"']+)["']/.ignoresCase())?.output.1 else { return "" }
            func number(_ found: Substring?) -> Int { found.flatMap { Int($0) }.map { min($0, 4000) } ?? 0 }
            let width = number(tag.firstMatch(of: /\swidth\s*=\s*["']?(\d+)(?:px)?;?["'\s\/>]/.ignoresCase())?.output.1)
            let height = number(tag.firstMatch(of: /\sheight\s*=\s*["']?(\d+)(?:px)?;?["'\s\/>]/.ignoresCase())?.output.1)
            let share = number(tag.firstMatch(of: /\swidth\s*=\s*["']?(\d+)(?:\.\d+)?%/.ignoresCase())?.output.1)
            let size = width + height + share == 0 || source.contains("#") ? "" : share > 0 ? "#mergrove=p\(share)x0" : "#mergrove=\(width)x\(height)"
            return "![\(tag.firstMatch(of: /alt\s*=\s*["']([^"']*)["']/.ignoresCase())?.output.1 ?? "Image")](\(source)\(size))"
        }
        // The same picture again, for GitHub's light side.
        text = text.replacing(/!\[[^\]]*\]\([^()\s]+#gh-light-mode-only\)/, with: "")
        text = text.replacing(/<a\s[^>]*?href\s*=\s*["']([^"']+)["'][^>]*>([\s\S]*?)<\/a>/.ignoresCase()) { match in
            let inside = match.output.2, pictures = inside.matches(of: /!\[[^\]]*\]\([^()\s]+\)/).map { String($0.output) }.joined(separator: " ")
            let words = inside.replacing(/!\[[^\]]*\]\([^()\s]+\)|<br\s*\/?>|\x{E002}/.ignoresCase(), with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            // Rows of buttons lose their boxes here, so the space between them does the separating.
            let shown = pictures.isEmpty ? "" : "[\(pictures)](\(match.output.1))\u{2003}"
            // Only a link around nothing but pictures can keep them, so words below a picture get their own.
            guard words.contains(/[^<>\s]/), !words.replacing(/<[^>]*>/, with: "").allSatisfy(\.isWhitespace) else { return shown }
            return shown + (shown.isEmpty ? "" : "<br>") + "[\(shown.isEmpty ? inside.trimmingCharacters(in: .whitespacesAndNewlines) : words)](\(match.output.1))"
        }
        text = breakCells(text).replacing(/<table(?:\s[^>]*)?>((?:(?!<table[\s>])[\s\S])*?)<\/table\s*>/.ignoresCase()) { pipes($0.output.1, &spans) }
        text = folds(text)
        text = text.replacing(/<h([1-6])[^>]*>([\s\S]*?)<\/h[1-6]>/.ignoresCase()) {
            // In Markdown a title is one line.
            "\n\n\(String(repeating: "#", count: Int($0.output.1) ?? 1)) \($0.output.2.replacing(/\s*(?:<br\s*\/?>|\n)\s*/.ignoresCase(), with: " ").trimmingCharacters(in: .whitespacesAndNewlines))\n\n"
        }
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
                let size = found.output.2.flatMap { $0.wholeMatch(of: /#mergrove=p?\d+x\d+/) }.map { String($0.output) } ?? "#mergrove=0x0"
                return "](\(found.output.1)\(size),\(link)"
            }
        }
        text = center(text)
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
        BlockList(items: items, repo: repo, ref: ref)
            .font(.system(size: 13.5)).lineSpacing(4).foregroundStyle(Palette.mist.opacity(0.92))
            .textSelection(.enabled)
            .frame(maxWidth: 740, alignment: .leading)
    }
}

/// The page's blocks, or those inside a part that opens.
private struct BlockList: View {
    let items: ArraySlice<Markdown.Item>, repo: String, ref: String

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(items) { item in
                HStack(alignment: .top, spacing: 12) {
                    if item.quoted { Capsule().fill(Palette.line).frame(width: 3) }
                    view(item, first: item.id == items.first?.id).opacity(item.quoted ? 0.75 : 1)
                        .multilineTextAlignment(item.centered ? .center : .leading).frame(maxWidth: item.centered ? .infinity : nil)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func view(_ item: Markdown.Item, first: Bool) -> some View {
        switch item.block {
        case .text(let text): LinkedText(text: text)
        case .heading(let level, let text): LinkedText(text: text).heading(level, first: first)
        case .item(let depth, let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Group {
                    // As characters, an empty box is smaller than a ticked one.
                    if marker == "☐" || marker == "☑" { Image(systemName: marker == "☑" ? "checkmark.square" : "square").font(.system(size: 12)).accessibilityLabel(marker == "☑" ? "Done" : "Not done") }
                    else { Text(marker).monospacedDigit() }
                }
                .foregroundStyle(Palette.lichen).frame(minWidth: 16, alignment: .trailing)
                LinkedText(text: text)
            }
            .padding(.leading, CGFloat(depth - 1) * 22).padding(.vertical, -3)
        case .code(let code, let language): CodeBlock(text: code, language: language)
        case .diagram(let source): DiagramView(source: source)
        case .table(let rows, let titled, let centered): TableView(rows: rows, titled: titled, centered: centered, repo: repo, ref: ref)
        case .pictures(let pictures):
            PictureRows(shares: pictures.map(\.share), centered: item.centered) { ForEach(pictures.indices, id: \.self) { RemoteImage(picture: pictures[$0], repo: repo, ref: ref) } }
        case .fold(let fold): FoldView(fold: fold, repo: repo, ref: ref, first: first)
        case .rule: Rectangle().fill(Palette.line).frame(height: 1).padding(.vertical, 6)
        }
    }
}

private enum HeadingSize { static func of(_ level: Int) -> CGFloat { level == 0 ? 13.5 : level == 1 ? 19 : level == 2 ? 16.5 : 14.5 } }
private extension View {
    func heading(_ level: Int, first: Bool) -> some View {
        font(.system(size: HeadingSize.of(level), weight: .medium)).foregroundStyle(Palette.mist).padding(.top, first ? 0 : level < 3 ? 12 : 6)
    }
}

/// A title that opens and closes what belongs to it. Closed, its pictures aren't even loaded.
private struct FoldView: View {
    let fold: Markdown.Fold, repo: String, ref: String, first: Bool
    @State private var clicked: Bool?
    @State private var hovering = false

    var body: some View {
        let isOpen = clicked ?? fold.isOpen
        VStack(alignment: .leading, spacing: 11) {
            Button { withAnimation(.snappy(duration: 0.24)) { clicked = !isOpen } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(hovering ? Palette.mist : Palette.lichen)
                        .rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 12).accessibilityHidden(true)
                        // At half the height of the title's capitals.
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + HeadingSize.of(fold.level) * 0.355 }
                    if fold.level > 0 { Text(fold.title).heading(fold.level, first: true) } else { Text(fold.title) }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).textSelection(.disabled).pointerStyle(.link).onHover { hovering = $0 }
            .accessibilityValue(isOpen ? "Open" : "Closed")
            .padding(.top, first || fold.level == 0 ? 0 : fold.level < 3 ? 12 : 6)
            if isOpen { BlockList(items: fold.items[...], repo: repo, ref: ref).transition(.opacity) }
        }
    }
}

/// Pictures next to each other, and below each other where the page is too narrow, like words in a line.
struct PictureRows: Layout {
    /// The part of the width each one asks for, or 0 for its own size.
    let shares: [Double]
    var centered = false
    private let gap = 8.0

    /// Which pictures share a line. Between two of them the web has a space, so three of 33% fit and two of 50% don't.
    static func lines(_ widths: [CGFloat], in room: CGFloat) -> [Range<Int>] {
        var lines: [Range<Int>] = [], start = 0, used = 0.0
        for (i, width) in widths.enumerated() {
            if i > start, used + room * 0.004 + width > room + 0.5 { lines.append(start..<i); start = i; used = 0 }
            used += width + (i > start ? room * 0.004 : 0)
        }
        return widths.isEmpty ? [] : lines + [start..<widths.count]
    }
    private func places(_ views: Subviews, in room: CGFloat) -> (places: [CGRect], size: CGSize) {
        let sizes = views.indices.map { i in views[i].sizeThatFits(ProposedViewSize(width: i < shares.count && shares[i] > 0 ? (room * shares[i]).rounded(.down) : room, height: nil)) }
        var places: [CGRect] = [], y = 0.0, widest = 0.0
        for line in Self.lines(sizes.map(\.width), in: room) {
            let words = sizes[line].reduce(0) { $0 + $1.width }, gap = line.count > 1 ? min(gap, max(0, room - words) / Double(line.count - 1)) : 0
            let width = words + gap * Double(line.count - 1), height = sizes[line].map(\.height).max() ?? 0
            var x = centered ? (room - width) / 2 : 0
            for size in sizes[line] { places.append(CGRect(origin: CGPoint(x: x, y: y + height - size.height), size: size)); x += size.width + gap }
            y += height + self.gap; widest = max(widest, width)
        }
        return (places, CGSize(width: centered ? room : widest, height: max(0, y - self.gap)))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { places(subviews, in: proposal.width.map { min($0, 740) } ?? 740).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, places(subviews, in: proposal.width.map { min($0, 740) } ?? bounds.width).places) {
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }
}

/// Words you can select keep the typing cursor everywhere, even over a link. So each link gets an area on top of it with
/// the hand, which also takes the click.
struct LinkedText: View {
    let text: AttributedString
    @Environment(\.openURL) private var openURL

    var body: some View {
        if text.runs.contains(where: { $0.link != nil }) {
            Text(text).overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                GeometryReader { page in
                    if let layout = layouts.first {
                        let origin = page[layout.origin], areas = Self.areas(text, layout.layout)
                        ForEach(areas.indices, id: \.self) { i in
                            Button { openURL(areas[i].link) } label: { Color.clear.contentShape(.rect) }.buttonStyle(.plain)
                                .contextMenu { Button("Copy Link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(areas[i].link.absoluteString, forType: .string) } }
                                .pointerStyle(.link).help(areas[i].link.absoluteString)
                                .frame(width: areas[i].place.width, height: areas[i].place.height)
                                .offset(x: origin.x + areas[i].place.minX, y: origin.y + areas[i].place.minY)
                        }
                    }
                }
                // The words themselves already say that they are links.
                .accessibilityHidden(true)
            }
        } else { Text(text) }
    }

    /// One area for each line that a link is on.
    private static func areas(_ text: AttributedString, _ layout: Text.Layout) -> [(link: URL, place: CGRect)] {
        var links: [(range: Range<Int>, link: URL)] = [], length = 0
        for run in text.runs {
            let end = length + text[run.range].utf16.count
            if let link = run.link { links.append((length..<end, link)) }
            length = end
        }
        guard let start = layout.flatMap({ $0.flatMap(\.characterIndices) }).min() else { return [] }
        return layout.flatMap { line in
            var found: [(link: URL, place: CGRect)] = []
            for run in line {
                for glyph in run {
                    guard let index = glyph.characterIndices.first, let link = links.first(where: { $0.range.contains(start.distance(to: index)) })?.link else { continue }
                    let place = glyph.typographicBounds.rect
                    if let last = found.last, last.link == link, abs(last.place.maxX - place.minX) < 1 { found[found.count - 1].place = last.place.union(place) }
                    else { found.append((link, place)) }
                }
            }
            return found
        }
    }
}

/// A table as wide as its words need. Long cells wrap; one with too many columns scrolls sideways.
private struct TableView: View {
    let rows: [[Markdown.Cell]], titled: Bool, centered: Set<Int>
    let repo: String, ref: String
    @State private var width: CGFloat = 640

    /// Pictures side by side share the width. Beside words they stay small.
    private func pictures(_ columns: Int) -> CGSize {
        let everywhere = columns > 0 && (0..<columns).allSatisfy { c in rows.contains { $0.count > c && $0[c].contains { if case .image = $0 { true } else { false } } } }
        return everywhere ? CGSize(width: max(90, ((width - 24 * CGFloat(columns - 1)) / CGFloat(columns)).rounded(.down)), height: 600) : CGSize(width: 240, height: 240)
    }

    var body: some View {
        let columns = rows.map(\.count).max() ?? 0, room = pictures(columns)
        ScrollView(.horizontal) {
            TableLayout(columns: columns, width: width, titled: titled, centered: centered) {
                Line()
                ForEach(rows.indices, id: \.self) { r in
                    ForEach(0..<columns, id: \.self) { c in
                        cell(c < rows[r].count ? rows[r][c] : [], room, centered.contains(c)).fontWeight(titled && r == 0 ? .medium : .regular)
                    }
                }
            }
            .font(.body13)
        }
        .scrollIndicators(.never)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
    @ViewBuilder private func cell(_ pieces: Markdown.Cell, _ room: CGSize, _ centered: Bool) -> some View {
        if pieces.count == 1, case .text(let text) = pieces[0] { LinkedText(text: text).multilineTextAlignment(centered ? .center : .leading) }
        else if pieces.isEmpty { Text("") }
        else {
            VStack(alignment: centered ? .center : .leading, spacing: 6) {
                ForEach(pieces.indices, id: \.self) { i in
                    switch pieces[i] {
                    case .text(let text): LinkedText(text: text).multilineTextAlignment(centered ? .center : .leading)
                    case .image(let picture): RemoteImage(picture: picture, repo: repo, ref: ref, room: room)
                    }
                }
            }
        }
    }
}

/// Rows and columns that measure every cell at the width it really gets. The first view is the line below the titles.
struct TableLayout: Layout {
    let columns: Int, width: CGFloat
    var titled = true
    var centered = Set<Int>()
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
        return CGSize(width: widths.reduce(0, +) + gap.width * CGFloat(max(0, widths.count - 1)), height: heights.reduce(0, +) + gap.height * CGFloat(heights.count) - (titled ? 3 : gap.height))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (widths, heights) = measure(subviews)
        var y = bounds.minY, cell = subviews.startIndex + 1
        if !titled { subviews[subviews.startIndex].place(at: bounds.origin, proposal: .zero) }
        for (r, height) in heights.enumerated() {
            var x = bounds.minX
            for (c, width) in widths.enumerated() {
                let middle = centered.contains(c)
                subviews[cell].place(at: CGPoint(x: middle ? x + width / 2 : x, y: y), anchor: middle ? .top : .topLeading, proposal: ProposedViewSize(width: width, height: height))
                x += width + gap.width; cell += 1
            }
            y += height + gap.height
            if titled, r == 0 { subviews[subviews.startIndex].place(at: CGPoint(x: bounds.minX, y: y - 3), proposal: ProposedViewSize(width: bounds.width, height: 1)); y += gap.height - 3 }
        }
    }
}

/// Pictures in posts. Ones hosted by GitHub load by themselves; for any other site you decide, since loading tells it you're reading.
struct RemoteImage: View {
    @Environment(Store.self) private var store
    let picture: Markdown.Picture
    let repo: String
    var ref = "HEAD"
    /// The most it may take in a table's cell. The table measures those, so a picture in one has a fixed size.
    var room: CGSize?
    @State private var image: NSImage?
    /// The file, if it holds a picture that moves.
    @State private var moving: Data?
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
                    .frame(width: fills ? nil : size.width > 0 ? min(size.width, limit.width) : inCell ? 64 : 240, height: size.height > 0 ? min(size.height, limit.height) : inCell ? min(max(size.width, 64), limit.width) : 90)
            }
        }
        .task(id: allowed) {
            guard trusted || allowed, image == nil else { return }
            let data = url.host() == nil ? try? await store.github().file(repo, url.path(percentEncoded: false), ref: ref) : await Pictures.shared.data(url)
            if let data, let made = NSImage(data: data) { moving = MovingPicture.moves(data) ? data : nil; withAnimation { image = made } } else { failed = true }
        }
    }

    private func picture(_ image: NSImage) -> some View {
        Group {
            if let moving, !reduceMotion { MovingPicture(data: moving).aspectRatio(image.size, contentMode: .fit) }
            else { Image(nsImage: image).resizable().scaledToFit() }
        }
        .frame(maxWidth: fills ? .infinity : shown(image.size).width, maxHeight: fills ? nil : shown(image.size).height, alignment: .leading)
        .frame(width: inCell ? shown(image.size).width : nil, height: inCell ? shown(image.size).height : nil)
        .clipShape(.rect(cornerRadius: 8)).accessibilityLabel(alt)
    }

    private var url: URL { picture.url }
    private var alt: String { picture.alt }
    private var size: CGSize { picture.size }
    private var link: URL? { picture.link }
    private var inCell: Bool { room != nil }
    /// It takes the part of the page that `PictureRows` gives it.
    private var fills: Bool { picture.share > 0 && !inCell }
    private var limit: CGSize { room ?? CGSize(width: 740, height: size == .zero ? 460 : 900) }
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

/// SwiftUI shows only the first frame of a GIF or an animated WebP or PNG. This plays them, one frame in memory at a time.
struct MovingPicture: NSViewRepresentable {
    let data: Data
    nonisolated static func moves(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source) as String? else { return false }
        return CGImageSourceGetCount(source) > 1 && ["com.compuserve.gif", "org.webmproject.webp", "public.png"].contains(type)
    }
    final class Screen: NSView {
        private var playing: UUID?
        override func makeBackingLayer() -> CALayer { let layer = CALayer(); layer.contentsGravity = .resizeAspect; return layer }
        override var wantsUpdateLayer: Bool { true }
        func play(_ data: Data) {
            wantsLayer = true
            let turn = UUID()
            playing = turn
            CGAnimateImageDataWithBlock(data as CFData, nil) { [weak self] _, frame, stop in
                MainActor.assumeIsolated {
                    guard let self, self.playing == turn else { stop.pointee = true; return }
                    self.layer?.contents = frame
                }
            }
        }
        func stop() { playing = nil }
    }
    func makeNSView(context: Context) -> Screen { let screen = Screen(); screen.play(data); return screen }
    func updateNSView(_ screen: Screen, context: Context) {}
    static func dismantleNSView(_ screen: Screen, coordinator: ()) { screen.stop() }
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
