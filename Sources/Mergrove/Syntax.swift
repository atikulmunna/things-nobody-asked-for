import SwiftUI

/// A stretch of code in one color. Places count UTF-16 units, as AppKit does.
struct Paint: Equatable, Sendable {
    enum Kind: CaseIterable, Sendable {
        case keyword, string, number, comment, type, call, key
        /// From the same theme, clear on the green and red of a diff as well.
        var color: Color {
            switch self {
            case .keyword: Color(hex: 0xF97EA8)
            case .string: Color(hex: 0x62C073)
            case .number: Color(hex: 0xFFAE00)
            case .comment: Color(hex: 0x9E9E9E)
            case .type: Color(hex: 0x2FD9C0)
            case .call: Color(hex: 0x49AEFF)
            case .key: Color(hex: 0x9CCBFF)
            }
        }
    }
    var start: Int, end: Int
    let kind: Kind
}

/// Finds the colors of code. It reads a language's marks and words rather than its grammar, which is enough to color it.
enum Syntax {
    static func paint(_ text: String, _ language: Language?) -> [Paint] {
        guard let language else { return [] }
        let scanner = Scanner(Array(text.utf16))
        scanner.run(language)
        return scanner.out
    }

    /// A diff only shows parts of a file, and both its old and its new version. Each version is read by itself.
    static func paint(_ lines: [DiffLine], path: String) -> [DiffLine] {
        guard let language = Language.of(path: path) else { return lines }
        var lines = lines, start = 0
        while start < lines.count {
            let end = lines[(start + 1)...].firstIndex { $0.kind == .hunk } ?? lines.count
            for side in [DiffLine.Kind.removed, .added] {
                let places = (start..<end).filter { lines[$0].kind == side || lines[$0].kind == .same }
                guard places.contains(where: { lines[$0].kind == side || side == .added }) else { continue }
                let lead = opening(places.map { lines[$0].text }, language)
                var paint = Syntax.paint(lead + places.map { lines[$0].text }.joined(separator: "\n"), language)[...], at = lead.utf16.count
                for place in places {
                    let end = at + lines[place].text.utf16.count
                    while let first = paint.first, first.end <= at { paint.removeFirst() }
                    let mine = paint.prefix { $0.start < end }.map { Paint(start: max($0.start, at) - at, end: min($0.end, end) - at, kind: $0.kind) }
                    if lines[place].kind == side || side == .added { lines[place].paint = mine }
                    at = end + 1
                }
            }
            start = end
        }
        return lines
    }

    /// What has to be put in front of a part that starts in the middle of a long comment or text.
    private static func opening(_ lines: [String], _ language: Language) -> String {
        let whole = lines.joined(separator: "\n")
        for block in language.blocks {
            let open = String(decoding: block.open, as: UTF16.self), close = String(decoding: block.close, as: UTF16.self)
            let ends = whole.range(of: close)?.lowerBound, begins = whole.range(of: open)?.lowerBound
            if let ends, begins.map({ ends < $0 }) ?? true { return open + "\n" }
            if ends == nil, begins == nil, open == "/*", let first = lines.first?.drop(while: \.isWhitespace), first == "*" || first.hasPrefix("* ") { return open + "\n" }
        }
        for quote in language.quotes where quote.lines && quote.open.count == 3 {
            let mark = String(decoding: quote.open, as: UTF16.self)
            guard let row = lines.firstIndex(where: { $0.contains(mark) }), let found = lines[row].range(of: mark) else { continue }
            let before = lines[row][..<found.lowerBound].trimmingCharacters(in: .whitespaces), after = lines[row][found.upperBound...].trimmingCharacters(in: .whitespaces)
            guard after.isEmpty || ",);]".contains(after.first!) else { return "" }
            if before.isEmpty {
                // On a line of its own it either starts or ends a text. After "def go():" it starts one.
                let previous = lines[..<row].last { !$0.allSatisfy(\.isWhitespace) }?.trimmingCharacters(in: .whitespaces)
                if (whole.components(separatedBy: mark).count - 1).isMultiple(of: 2) || previous?.last.map({ ":{=(".contains($0) }) ?? false { return "" }
                return mark + "\n"
            }
            return "=(,:[+".contains(before.last!) || before.hasSuffix("return") || before.last!.isLetter && before.count <= 2 ? "" : mark + "\n"
        }
        return ""
    }

    static func colored(_ text: String, _ paint: [Paint], strength: Double = 1) -> AttributedString {
        guard !paint.isEmpty else { return AttributedString(text) }
        let units = Array(text.utf16)
        var whole = AttributedString(), at = 0
        for piece in paint where piece.start >= at && piece.end <= units.count {
            if piece.start > at { whole += AttributedString(String(decoding: units[at..<piece.start], as: UTF16.self)) }
            var part = AttributedString(String(decoding: units[piece.start..<piece.end], as: UTF16.self))
            part.foregroundColor = piece.kind.color.opacity(strength)
            whole += part
            at = piece.end
        }
        if at < units.count { whole += AttributedString(String(decoding: units[at...], as: UTF16.self)) }
        return whole
    }
}

private func u(_ character: Unicode.Scalar) -> UInt16 { UInt16(truncatingIfNeeded: character.value) }

private final class Scanner {
    let s: [UInt16]
    var i = 0, end: Int, out: [Paint] = []
    private var level = 0
    /// Files come from anywhere. One made to be read over and over again stops getting colors instead of holding up the app.
    private var budget: Int

    init(_ s: [UInt16]) { self.s = s; end = s.count; budget = s.count * 12 + 20_000 }

    // MARK: Small steps

    private func at(_ k: Int) -> UInt16 { k >= 0 && k < end ? s[k] : 0 }
    private func has(_ word: [UInt16], _ k: Int) -> Bool {
        guard k >= 0, k + word.count <= end else { return false }
        for j in 0..<word.count where s[k + j] != word[j] { return false }
        return true
    }
    private func add(_ from: Int, _ to: Int, _ kind: Paint.Kind) {
        guard to > from else { return }
        if let last = out.last, last.kind == kind, last.end == from { out[out.count - 1].end = to } else { out.append(Paint(start: from, end: to, kind: kind)) }
    }
    private var more: Bool { budget -= 1; return i < end && budget > 0 }
    private func space(_ c: UInt16) -> Bool { c == 32 || c == 9 || c == 13 || c == 10 }
    private func digit(_ c: UInt16) -> Bool { c >= 48 && c <= 57 }
    private func letter(_ c: UInt16) -> Bool { c >= 97 && c <= 122 || c >= 65 && c <= 90 || c == 95 || c > 127 }
    private func lineEnd(_ from: Int) -> Int { var k = from; while k < end, s[k] != 10 { k += 1 }; budget -= k - from; return k }
    private func skipSpaces(_ from: Int) -> Int { var k = from; while k < end, s[k] == 32 || s[k] == 9 { k += 1 }; return k }
    private func find(_ word: [UInt16], _ from: Int) -> Int? {
        var k = from
        while k + word.count <= end { if s[k] == word[0], has(word, k) { budget -= k - from; return k }; k += 1 }
        budget -= max(0, end - from)
        return nil
    }
    private func text(_ a: Int, _ b: Int) -> String { String(decoding: s[a..<max(a, b)], as: UTF16.self) }
    /// Reads one part with another language, such as a script in a page.
    private func part(_ to: Int, _ language: Language) {
        let whole = end; end = min(to, whole)
        level += 1; if level < 12 { run(language) }; level -= 1
        i = max(i, end); end = whole
    }

    func run(_ l: Language) {
        switch l.shape {
        case .code: code(l)
        case .markup: markup()
        case .style: style(l)
        case .yaml: yaml(l)
        case .markdown: markdown()
        case .make: make(l)
        case .diff: diff()
        }
    }

    // MARK: Programming languages

    private static let shown = Set("function func fun fn def macro_rules sub proc".split(separator: " ").map(String.init))
    private static let typed = Set("class struct enum interface trait protocol extension actor type typealias impl record contract".split(separator: " ").map(String.init))
    private static let commandWords = Set("then do else elif if while until time exec eval".split(separator: " ").map(String.init))
    private static let instructions = Set("FROM RUN CMD LABEL MAINTAINER EXPOSE ENV ADD COPY ENTRYPOINT VOLUME USER WORKDIR ARG ONBUILD STOPSIGNAL HEALTHCHECK SHELL AS".split(separator: " ").map(String.init))
    private static let scripts = Set(["run", "script", "command", "before_script", "after_script", "entrypoint", "args"])

    private func code(_ l: Language, until stop: (open: UInt16, close: UInt16)? = nil) {
        var depth = 0, before = "", last: UInt16 = 0, fresh = true, command = l.commands && !l.docker, heredocs: [(mark: [UInt16], indented: Bool)] = []
        while more {
            let c = s[i]
            if c == 10 {
                let goesOn = last == 92
                i += 1
                for doc in heredocs {
                    let from = i
                    while i < end {
                        let stop = lineEnd(i), k = doc.indented ? skipSpaces(i) : i
                        let done = has(doc.mark, k) && k + doc.mark.count == stop
                        i = min(stop + 1, end)
                        if done || budget <= 0 { break }
                    }
                    add(from, i, .string)
                }
                heredocs = []
                if !goesOn { command = l.commands && !l.docker; before = "" }
                fresh = !goesOn; last = goesOn ? 0 : last
                continue
            }
            if space(c) { i += 1; continue }
            if let stop {
                if c == stop.close { if depth == 0 { return }; depth -= 1 } else if c == stop.open { depth += 1 }
            }
            // The longer mark first, for languages where a block starts like a line.
            if let block = l.blocks.first(where: { has($0.open, i) }) {
                let from = i
                i = find(block.close, i + block.open.count).map { $0 + block.close.count } ?? end
                add(from, i, .comment); continue
            }
            if l.comments.contains(where: { has($0, i) }), !l.spacedComments || i == 0 || space(at(i - 1)) || at(i - 1) == u(";") || at(i - 1) == u("(") {
                let from = i; i = lineEnd(i); add(from, i, .comment); continue
            }
            if let mark = l.rawMark, c == mark, raw(i, i) { last = 34; fresh = false; continue }
            if let quote = l.quotes.first(where: { has($0.open, i) }), opens(quote, l) {
                let from = i
                string(quote, l, from)
                if l.namesKeys || l.assigns && fresh, at(skipSpaces(i)) == (l.namesKeys ? u(":") : u("=")), out.last?.start == from { out.removeLast(); add(from, i, .key) }
                last = 34; fresh = false; command = false; before = ""; continue
            }
            if l.regex, c == u("/"), regex(last, before) { last = 34; fresh = false; continue }
            if l.tags, c == u("<"), element(l, last, before) { last = 41; before = ""; fresh = false; continue }
            if l.assigns, fresh, c == u("[") {
                let stop = lineEnd(i)
                var k = i; while k < stop, s[k] != 61, s[k] != 44, s[k] != 35 { k += 1 }
                while k > i, space(at(k - 1)) { k -= 1 }
                if at(k - 1) == u("]"), k == stop || at(skipSpaces(k)) == 35 || at(k) == 13 { add(i, k, .type); i = k; fresh = false; continue }
            }
            if l.directives, c == u("#") || c == 92, letter(at(i + 1)) || at(i + 1) == 32 && fresh {
                let from = i; i = skipSpaces(i + 1); while letter(at(i)) { i += 1 }
                add(from, i, .keyword)
                if ["include", "import"].contains(text(skipSpaces(from + 1), i)), at(skipSpaces(i)) == u("<") {
                    let open = skipSpaces(i), stop = lineEnd(open)
                    if let close = find([u(">")], open), close < stop { add(open, close + 1, .string); i = close + 1 }
                }
                last = 97; fresh = false; continue
            }
            if l.decorators, c == u("@"), letter(at(i + 1)) {
                let from = i; i += 1; while letter(at(i)) || digit(at(i)) || at(i) == 46 && letter(at(i + 1)) { i += 1 }
                add(from, i, .call); last = 97; fresh = false; continue
            }
            if l.variables, c == u("$") {
                let next = at(i + 1), from = i
                if next == u("{") {
                    let stop = lineEnd(i); i = find([u("}")], i).flatMap { $0 < stop ? $0 + 1 : nil } ?? i + 2
                    add(from, i, .key); last = 97; command = false; fresh = false; continue
                }
                if next == u("(") { i += 2; if stop?.open == u("(") { depth += 1 }; command = l.commands; last = 40; fresh = false; continue }
                if letter(next) || digit(next) || "@#?*!$_".utf16.contains(next) {
                    i += 2; if letter(next) { while letter(at(i)) || digit(at(i)) || at(i) == 58 && l.ignoresCase && letter(at(i + 1)) { i += 1 } }
                    add(from, i, .key); last = 97; command = false; fresh = false; continue
                }
            }
            if digit(c) || c == 46 && digit(at(i + 1)) && !letter(at(i - 1)) {
                let from = i; number(); add(from, i, .number); last = 48; fresh = false; command = false; continue
            }
            if (l.commands || l.ignoresCase && l.variables), c == 45, space(at(i - 1)), letter(at(i + 1)) || at(i + 1) == 45 {
                let from = i; while letter(at(i)) || digit(at(i)) || at(i) == 45 { i += 1 }
                add(from, i, .key); last = 97; fresh = false; continue
            }
            if letter(c) || l.letters.contains(c) && (l.commands || c == 36) {
                word(l, &before, &last, &command, fresh); fresh = false; continue
            }
            if l.commands {
                if c == u("<"), at(i + 1) == u("<"), at(i + 2) != u("<") { if let doc = heredoc() { heredocs.append(doc); last = 97; continue } }
                if "|&;({".utf16.contains(c) { command = true } else if "<>[".utf16.contains(c) { command = false }
            }
            if c == 92, at(i + 1) != 10, at(i + 1) != 13 { i += 1 }
            last = c; i += 1; fresh = false
        }
    }

    private func word(_ l: Language, _ before: inout String, _ last: inout UInt16, _ command: inout Bool, _ fresh: Bool) {
        let from = i
        while letter(at(i)) || digit(at(i)) || l.letters.contains(at(i)) { i += 1 }
        budget -= (i - from) / 4
        let plain = text(from, i), name = l.ignoresCase ? plain.lowercased() : plain, next = at(skipSpaces(i))
        defer { last = 97; before = name }

        if l.prefixes.contains(plain.lowercased()), let quote = l.quotes.first(where: { has($0.open, i) }) { string(quote, l, from); return }
        if l.rawMark != nil, name == "r" || name == "br", at(i) == 34 || at(i) == 35, raw(from, i) { return }
        if l.docker, fresh || before == "from" || name == "AS", Self.instructions.contains(plain.uppercased()), fresh || plain.uppercased() == "AS" {
            add(from, i, .keyword); command = ["RUN", "CMD", "ENTRYPOINT"].contains(plain.uppercased()); return
        }
        if l.assigns, fresh {
            var k = i; while letter(at(k)) || digit(at(k)) || at(k) == 45 || at(k) == 46 { k += 1 }
            if at(skipSpaces(k)) == u("="), at(skipSpaces(k) + 1) != u("=") { i = k; add(from, i, .key); return }
        }

        let member = last == 46 && at(from - 1) == 46 && at(from - 2) != 46
        if l.commands {
            if l.words.contains(name), command || name == "in" || name == "do" { add(from, i, .keyword); command = Self.commandWords.contains(name); return }
            // Settings in front of a command belong to it: PORT=80 npm start
            if at(i) == u("=") , !plain.contains(where: { "/.:".contains($0) }) { add(from, i, .key); i += 1; if at(i) != 32 { value(l) }; return }
            if command { add(from, i, .call); command = plain == "sudo" || plain == "env" }
            return
        }
        if !member {
            if l.words.contains(name) { add(from, i, .keyword); return }
            if l.values.contains(name) { add(from, i, .number); return }
            if l.types.contains(name) { add(from, i, .type); return }
        }
        if Self.shown.contains(before) { add(from, i, .call); return }
        if Self.typed.contains(before) { add(from, i, .type); return }
        if l.variables, l.ignoresCase, plain.contains("-") { add(from, i, .call); return }
        if member, at(i) == 40 { add(from, i, .call); return }
        if l.capitalsAreTypes, let first = plain.utf8.first, first >= 65, first <= 90 {
            // LIKE_THIS is a constant, LikeThis a type.
            add(from, i, plain.utf8.count > 1 && !plain.utf8.contains { $0 >= 97 && $0 <= 122 } ? (at(i) == 40 ? .call : .number) : .type); return
        }
        if at(i) == 40 || next == 40 && l.ignoresCase || at(i) == 33 && at(i + 1) == 40 { add(from, i, .call) }
    }

    /// The rest of NAME=value in a shell, up to a space.
    private func value(_ l: Language) {
        while i < end, budget > 0, !space(s[i]) {
            budget -= 1
            if let quote = l.quotes.first(where: { has($0.open, i) }) { string(quote, l, i); continue }
            if s[i] == u("$") || s[i] == u(";") || s[i] == u("|") || s[i] == u("&") || s[i] == u(")") { return }
            i += 1
        }
    }

    private func number() {
        let hex = at(i) == 48 && (at(i + 1) == 120 || at(i + 1) == 88)
        while i < end {
            let c = s[i]
            if digit(c) || letter(c) && c < 128 { i += 1; if !hex, c == 101 || c == 69, at(i) == 45 || at(i) == 43, digit(at(i + 1)) { i += 1 } }
            else if c == 46, digit(at(i + 1)) { i += 1 } else { break }
        }
    }

    private func opens(_ q: Language.Quote, _ l: Language) -> Bool {
        // An apostrophe in a word, as in "don't", starts nothing.
        if q.open == [39], !l.commands, letter(at(i - 1)) || digit(at(i - 1)) { return false }
        guard q.single else { return true }
        if at(i + 1) == 92 { return true }
        return at(i + 2) == 39 || at(i + 3) == 39 && at(i + 1) >= 0xD800
    }

    private func string(_ q: Language.Quote, _ l: Language, _ from: Int) {
        while !has(q.open, i) { i += 1 }
        let kept = out.count, before = out.last, line = lineEnd(i)
        var piece = from
        i += q.open.count
        while more {
            let c = s[i]
            if q.fills, !l.filling.isEmpty, level < 12, has(l.filling, i) {
                add(piece, i, .string)
                i += l.filling.count
                let open = l.filling.last!, whole = end
                if !q.lines { end = min(whole, line) }
                level += 1; code(l, until: (open, open == 40 ? 41 : 125)); level -= 1
                end = whole
                if at(i) == (open == 40 ? 41 : 125) { i += 1 }
                piece = i
                continue
            }
            if c == q.escape { i += 2; continue }
            if has(q.close, i) { i += q.close.count; add(piece, i, .string); return }
            if c == 10, !q.lines { break }
            i += 1
        }
        i = min(i, end)
        // A single mark that never closes is more likely a stray one than a text that runs to the end.
        if q.lines, q.close.count == 1 {
            // Taking it back includes the piece before, which may have grown into this one.
            out.removeLast(out.count - kept)
            if let before { out[kept - 1] = before }
            i = min(line, end); add(from, i, .string)
        } else { add(piece, i, .string) }
    }

    /// A tag in JavaScript with everything in it, because the words between tags are text and not code.
    private func element(_ l: Language, _ last: UInt16, _ before: String) -> Bool {
        guard startsTag(), at(i + 1) == 47 || last != 97 && last != 41 && last != 93 && last != 48 || ["return", "case", "default", "else"].contains(before) else { return false }
        // Counted rather than nested, so a page with thousands of tags inside each other can't exhaust the app.
        var inside = 0
        repeat {
            if startsTag() { inside += tag(l) } else if at(i) == 123 { braces(l) } else { i += 1 }
        } while inside > 0 && more
        return true
    }
    private func startsTag() -> Bool {
        guard at(i) == 60 else { return false }
        let closing = at(i + 1) == 47, next = at(closing ? i + 2 : i + 1)
        guard letter(next) || next == 62 else { return false }
        // <T,>(x) and <T extends U>(x) are generic functions.
        var k = i + 1; while letter(at(k)) || digit(at(k)) { k += 1 }
        return at(k) != 44 && !has(Array(" extends ".utf16), k)
    }
    private func braces(_ l: Language) {
        i += 1
        guard level < 12 else { return }
        level += 1; code(l, until: (123, 125)); level -= 1
        if at(i) == 125 { i += 1 }
    }
    /// Reads <a b="c">, </a> or <a />, and says how much deeper the text after it is.
    private func tag(_ l: Language) -> Int {
        let closing = at(i + 1) == 47
        i += closing ? 2 : 1
        tagName()
        while more, s[i] != 62 {
            let c = s[i]
            if closing, c == 10 { return -1 }
            if c == 47, at(i + 1) == 62 { i += 2; return 0 }
            if c == 34 || c == 39 { let from = i; i = find([c], i + 1).map { $0 + 1 } ?? lineEnd(i); add(from, i, .string) }
            else if c == 123 { braces(l) }
            else if letter(c) { let from = i; while letter(at(i)) || digit(at(i)) || at(i) == 45 || at(i) == 58 { i += 1 }; add(from, i, .key) }
            else { i += 1 }
        }
        i = min(i + 1, end)
        return closing ? -1 : 1
    }
    private func tagName() {
        let from = i
        while letter(at(i)) || digit(at(i)) || at(i) == 45 || at(i) == 46 { i += 1 }
        if i > from { add(from, i, s[from] >= 65 && s[from] <= 90 ? .type : .keyword) }
    }

    /// #"text"# in Swift, r#"text"# in Rust.
    private func raw(_ from: Int, _ start: Int) -> Bool {
        var k = start, marks = 0
        while at(k) == 35 { marks += 1; k += 1 }
        guard at(k) == 34, marks < 20 else { return false }
        let close = [34] + Array(repeating: UInt16(35), count: marks)
        i = find(close, k + 1).map { $0 + close.count } ?? end
        add(from, i, .string)
        return true
    }

    private func regex(_ last: UInt16, _ before: String) -> Bool {
        guard last == 0 || "=(,:[!&|?{};\n+".utf16.contains(last) || last == 97 && ["return", "case", "typeof"].contains(before), at(i + 1) != 47, at(i + 1) != 42 else { return false }
        var k = i + 1, inside = false
        while k < end, s[k] != 10 {
            if s[k] == 92 { k += 2; continue }
            if s[k] == 91 { inside = true } else if s[k] == 93 { inside = false }
            else if s[k] == 47, !inside {
                k += 1; while letter(at(k)) { k += 1 }
                add(i, k, .string); i = k; return true
            }
            k += 1
        }
        budget -= k - i
        return false
    }

    private func heredoc() -> (mark: [UInt16], indented: Bool)? {
        var k = i + 2
        let indented = at(k) == 45 || at(k) == 126
        if indented { k += 1 }
        k = skipSpaces(k)
        if at(k) == 39 || at(k) == 34 { k += 1 }
        let from = k; while letter(at(k)) || digit(at(k)) { k += 1 }
        guard k > from else { return nil }
        let mark = Array(s[from..<k])
        if at(k) == 39 || at(k) == 34 { k += 1 }
        add(i, k, .string); i = k
        return (mark, indented)
    }

    // MARK: Other kinds of files

    private func markup() {
        while more {
            let c = s[i]
            if c == u("<") {
                if has(Array("<!--".utf16), i) { let from = i; i = find(Array("-->".utf16), i).map { $0 + 3 } ?? end; add(from, i, .comment); continue }
                let next = at(i + 1)
                if letter(next) || next == 47 || next == 33 || next == 63 { tag(); continue }
            } else if c == u("{"), at(i + 1) == u("{") || at(i + 1) == u("%") || at(i + 1) == u("#") {
                let from = i, mark = at(i + 1) == u("{") ? u("}") : at(i + 1)
                let stop = lineEnd(i)
                if let close = find([mark, u("}")], i + 2), close < stop { i = close + 2; add(from, i, mark == 35 ? .comment : .call); continue }
            } else if c == u("&") {
                var k = i + 1; while letter(at(k)) || digit(at(k)) || at(k) == 35 { k += 1 }
                if at(k) == 59, k > i + 1 { add(i, k + 1, .number); i = k + 1; continue }
            }
            i += 1
        }
    }
    private func tag() {
        let closing = at(i + 1) == 47
        i += 1; if closing || at(i) == 33 || at(i) == 63 { i += 1 }
        let from = i; while letter(at(i)) || digit(at(i)) || at(i) == 45 || at(i) == 58 || at(i) == 46 { i += 1 }
        add(from, i, .keyword)
        let name = text(from, min(i, from + 12)).lowercased()
        var alone = false
        while more, s[i] != 62 {
            let c = s[i]
            if c == 34 || c == 39 {
                let open = i, stop = lineEnd(i)
                i = find([c], i + 1).map { $0 + 1 } ?? stop
                add(open, i, .string)
            } else if letter(c) || c == 64 || c == 58 || c == 35 {
                let start = i; i += 1; while letter(at(i)) || digit(at(i)) || at(i) == 45 || at(i) == 58 || at(i) == 46 || at(i) == 64 { i += 1 }
                add(start, i, at(start - 1) == 61 ? .string : .key)
            } else { alone = c == 47; i += 1 }
        }
        if i < end { i += 1 }
        if !closing, !alone, name == "script" || name == "style" {
            part(find(Array("</\(name)".utf16), i) ?? end, name == "script" ? .typescript : .scss)
        }
    }

    private func style(_ l: Language) {
        while more {
            let c = s[i]
            if space(c) { i += 1; continue }
            if has([47, 42], i) { let from = i; i = find([42, 47], i + 2).map { $0 + 2 } ?? end; add(from, i, .comment); continue }
            if !l.comments.isEmpty, has([47, 47], i), at(i - 1) != 58 { let from = i; i = lineEnd(i); add(from, i, .comment); continue }
            if c == 34 || c == 39, let quote = l.quotes.first(where: { has($0.open, i) }) { string(quote, l, i); continue }
            if c == u("@") { let from = i; i += 1; while letter(at(i)) || at(i) == 45 { i += 1 }; add(from, i, .keyword); continue }
            if c == u("!") || c == u("$") { let from = i; i += 1; while letter(at(i)) || digit(at(i)) || at(i) == 45 { i += 1 }; add(from, i, c == 33 ? .keyword : .key); continue }
            if digit(c) || (c == 46 || c == 45) && (digit(at(i + 1)) || at(i + 1) == 46 && digit(at(i + 2))) {
                let from = i; i += 1; while digit(at(i)) || letter(at(i)) || at(i) == 46 || at(i) == 37 { i += 1 }; add(from, i, .number); continue
            }
            if letter(c) || c == 45 || c == 46 || c == 35 || c == 38 || c == 58 && !space(at(i + 1)) {
                let from = i; i += 1; while letter(at(i)) || digit(at(i)) || at(i) == 45 { i += 1 }
                // What comes first tells a rule's name from a setting: an opening bracket or the end of the line.
                var k = i, end = at(k)
                while k < self.end, !"{;}".utf16.contains(s[k]), k - i < 400 { k += 1 }
                end = at(k); budget -= (k - i) / 8
                if at(from - 1) == 40 || at(from - 1) == 91 { add(from, i, at(i) == 40 ? .call : .key) }
                else if end == u("{") { add(from, i, c == 46 || c == 35 ? .type : c == 58 ? .call : .keyword) }
                else if c == 35 { add(from, i, .number) }
                else if at(i) == 40 { add(from, i, .call) }
                else if at(skipSpaces(i)) == 58, c != 58 { add(from, i, .key) }
                else if c == 45, at(from + 1) == 45 { add(from, i, .key) }
                continue
            }
            i += 1
        }
    }

    private func yaml(_ l: Language) {
        while more {
            let stop = lineEnd(i)
            var k = skipSpaces(i), column = k - i
            let start = i
            while at(k) == 45, at(k + 1) == 32 { k = skipSpaces(k + 1); column = k - start }
            if at(k) == 35 { add(k, stop, .comment); i = min(stop + 1, end); continue }
            var name = "", from = k
            if at(k) == 34 || at(k) == 39 { if let close = find([s[k]], k + 1), close < stop { from = close + 1 } }
            var colon = from
            while colon < stop, !(s[colon] == 58 && (colon + 1 == stop || space(at(colon + 1)))), !(s[colon] == 35 && space(at(colon - 1))), from > k ? s[colon] == 58 || s[colon] == 32 : !"\"'{[".utf16.contains(s[colon]) { colon += 1 }
            if colon < stop, s[colon] == 58 { add(k, colon, .key); name = text(k, min(colon, k + 24)); k = skipSpaces(colon + 1) }
            else { column = skipSpaces(start) - start }
            if at(k) == 124 || at(k) == 62, blank(k + 1, stop) {
                // The indented lines below are one text; under "run" they are commands.
                i = min(stop + 1, end)
                var last = i
                while last < end, budget > 0 {
                    let stop = lineEnd(last), inner = skipSpaces(last)
                    guard inner >= stop || at(inner) == 13 || inner - last > column else { break }
                    last = min(stop + 1, end)
                }
                if Self.scripts.contains(name) { part(last, .shell) } else { add(i, last, .string); i = last }
                continue
            }
            i = k
            values(stop, l, script: Self.scripts.contains(name))
            i = min(stop + 1, end)
        }
    }
    private func blank(_ from: Int, _ to: Int) -> Bool {
        var k = from; while k < to, digit(s[k]) || s[k] == 43 || s[k] == 45 { k += 1 }
        k = skipSpaces(k); return k >= to || at(k) == 13 || at(k) == 35
    }
    private func values(_ stop: Int, _ l: Language, script: Bool) {
        if script, i < stop, !"\"'[{".utf16.contains(s[i]) { part(stop, .shell); return }
        while i < stop, budget > 0 {
            budget -= 1
            let c = s[i]
            if space(c) || ",[]{}".utf16.contains(c) { i += 1; continue }
            if c == 35, space(at(i - 1)) { add(i, stop, .comment); i = stop; return }
            if c == 34 || c == 39 {
                let from = i; i += 1
                while i < stop, s[i] != c { i += s[i] == 92 && c == 34 ? 2 : 1 }
                i = min(i + 1, stop)
                add(from, i, at(skipSpaces(i)) == 58 ? .key : .string); continue
            }
            let from = i; while i < stop, !space(s[i]), !",]}".utf16.contains(s[i]) || has(Array("}}".utf16), i) { i += has(Array("}}".utf16), i) ? 2 : 1 }
            if c == 38 || c == 42 || c == 33 { add(from, i, .type); continue }
            if at(i - 1) == 58, i < stop { add(from, i - 1, .key); continue }
            let word = text(from, min(i, from + 40))
            if l.values.contains(word.lowercased()) || word.wholeMatch(of: /[-+]?[\d][\d._]*[a-zA-Z%]{0,2}/) != nil { add(from, i, .number) }
            else if word.hasPrefix("${{") { while i < stop, !has(Array("}}".utf16), i) { i += 1 }; i = min(i + 2, stop); add(from, i, .key) }
        }
    }

    private func make(_ l: Language) {
        var shell = l; shell.shape = .code
        while more {
            let stop = lineEnd(i)
            if at(i) == 9 { part(stop, shell); i = min(stop + 1, end); continue }
            var k = i; while k < stop, !":=#".utf16.contains(s[k]) { k += 1 }
            if at(k) == 35 { add(k, stop, .comment); if k == skipSpaces(i) { i = min(stop + 1, end); continue } }
            if k < stop, at(k) == 58, at(k + 1) != 61 { add(i, k, .call) } else if k < stop, at(k) == 61 || at(k) == 58 {
                var name = k; while name > i, space(at(name - 1)) || "+?".utf16.contains(at(name - 1)) { name -= 1 }
                add(i, name, .key)
            }
            i = max(k, i)
            while i < stop, at(i) != 35 {
                if at(i) == 36, at(i + 1) == 40, let close = find([41], i), close < stop { add(i, close + 1, .key); i = close + 1 } else { i += 1 }
            }
            i = min(stop + 1, end)
        }
    }

    private func markdown() {
        var fenced = false
        while more {
            let stop = lineEnd(i), k = skipSpaces(i)
            if has([96, 96, 96], k) { fenced.toggle(); add(k, stop, .comment); i = min(stop + 1, end); continue }
            if !fenced {
                if at(k) == 35 { add(k, stop, .keyword); i = min(stop + 1, end); continue }
                i = k
                while i < stop, budget > 0 {
                    if s[i] == 96, let close = find([96], i + 1), close < stop { add(i, close + 1, .string); i = close + 1; continue }
                    if s[i] == 93, at(i + 1) == 40, let close = find([41], i), close < stop { add(i + 2, close, .key); i = close + 1; continue }
                    i += 1
                }
            }
            i = min(stop + 1, end)
        }
    }

    private func diff() {
        while more {
            let stop = lineEnd(i), c = s[i]
            if has([64, 64], i) || has(Array("diff ".utf16), i) || has(Array("index ".utf16), i) { add(i, stop, .comment) }
            else if c == 43 { add(i, stop, .keyword) } else if c == 45 { add(i, stop, .number) }
            i = min(stop + 1, end)
        }
    }
}

/// A file as the code page shows it, with the colors worked out while it loads.
struct CodeFile: Sendable {
    let data: Data
    var lines: [LogText.Line] = []
    var paint: [Paint] = []
    var isText: Bool { !data.prefix(8000).contains(0) }
    /// How long it is, for the row above it. A line break at the end doesn't begin another line.
    var facts: String {
        let count = lines.last?.text.isEmpty == true ? lines.count - 1 : lines.count
        let size = Int64(data.count).formatted(.byteCount(style: .file))
        return data.isEmpty ? "Empty" : count == 0 ? size : "\(count.formatted()) line\(count == 1 ? "" : "s"), \(size)"
    }

    init(_ data: Data, path: String) {
        self.data = data
        guard data.count <= 2_000_000, isText else { return }
        let text = String(decoding: data, as: UTF8.self)
        lines = text.components(separatedBy: "\n").map { LogText.Line(text: $0, isError: false, isHeading: false) }
        paint = Syntax.paint(text, Language.of(path: path) ?? (text.hasPrefix("#!") ? (text.prefix(60).contains("python") ? .python : .shell) : nil))
    }
}
