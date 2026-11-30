import AppKit
import CoreText

/// One emoji from Resources/emoji.json (made by Scripts/make-emoji.swift).
struct Emoji: Decodable, Hashable {
    /// The emoji itself.
    let e: String
    /// Unicode name, e.g. "face with tears of joy".
    let n: String
    /// CLDR search keywords, separated by " | ".
    let k: String?
    /// Light to dark skin tone variants, when it has them.
    let s: [String]?

    /// The emoji in a skin tone (0 is the default yellow, 1–5 light to dark).
    func withTone(_ tone: Int) -> String {
        guard tone > 0, let s, tone <= s.count else { return e }
        return s[tone - 1]
    }
}

struct EmojiGroup: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let items: [Emoji]
}

/// The emoji list, search, recently used emoji and the skin tone.
@MainActor
final class EmojiCatalog: ObservableObject {
    static let shared = EmojiCatalog()

    static let toneSamples = ["✋", "✋🏻", "✋🏼", "✋🏽", "✋🏾", "✋🏿"]
    static let toneNames = ["Default", "Light", "Medium-Light", "Medium", "Medium-Dark", "Dark"]
    private static let maxRecents = 24

    @Published private(set) var groups: [EmojiGroup] = []
    @Published private(set) var recents: [String]
    @Published var skinTone: Int {
        didSet { defaults.set(skinTone, forKey: "emojiSkinTone") }
    }

    private let defaults = Prefs.shared.defaults
    private var byString: [String: Emoji] = [:]
    private var index: [(emoji: Emoji, name: String, words: [String], keywords: [String])] = []
    private var loading = false

    private init() {
        recents = defaults.stringArray(forKey: "recentEmoji") ?? []
        skinTone = defaults.integer(forKey: "emojiSkinTone")
    }

    /// Loads the list in the background, leaving out emoji this Mac can't draw yet.
    func load() {
        guard groups.isEmpty, !loading else { return }
        loading = true
        Task.detached(priority: .userInitiated) {
            let groups = Self.readGroups()
            await MainActor.run { EmojiCatalog.shared.install(groups) }
        }
    }

    func emoji(for string: String) -> Emoji? { byString[string] }

    func noteUsed(_ string: String) {
        recents.removeAll { $0 == string }
        recents.insert(string, at: 0)
        if recents.count > Self.maxRecents { recents.removeLast(recents.count - Self.maxRecents) }
        defaults.set(recents, forKey: "recentEmoji")
    }

    func setRecents(_ strings: [String]) {
        recents = strings
    }

    /// Emoji whose name or keywords start with (or contain) every word of the query, best first.
    func search(_ query: String) -> [Emoji] {
        let terms = Self.fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return [] }
        var results: [(score: Int, order: Int, emoji: Emoji)] = []
        for (order, entry) in index.enumerated() {
            var total = 0
            var matched = true
            for term in terms {
                // A whole word ("lol" for 😂) beats the start of one ("lol" in lollipop).
                if entry.words.contains(term) || entry.keywords.contains(term) { total += 0 }
                else if entry.name.hasPrefix(term) { total += 1 }
                else if entry.words.contains(where: { $0.hasPrefix(term) }) { total += 2 }
                else if entry.keywords.contains(where: { $0.hasPrefix(term) }) { total += 3 }
                else if entry.name.contains(term) { total += 4 }
                else if entry.keywords.contains(where: { $0.contains(term) }) { total += 5 }
                else { matched = false; break }
            }
            if matched { results.append((total, order, entry.emoji)) }
        }
        return results.sorted { ($0.score, $0.order) < ($1.score, $1.order) }.map(\.emoji)
    }

    // MARK: Private

    private func install(_ groups: [EmojiGroup]) {
        self.groups = groups
        loading = false
        for emoji in groups.flatMap(\.items) {
            byString[emoji.e] = emoji
            emoji.s?.forEach { byString[$0] = emoji }
            let name = Self.fold(emoji.n)
            let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            let keywords = (emoji.k ?? "").components(separatedBy: " | ")
                .flatMap { phrase in [phrase] + phrase.split(separator: " ").map(String.init) }
                .map(Self.fold)
            index.append((emoji, name, words, keywords))
        }
    }

    private nonisolated static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private nonisolated static let groupStyle: [String: (title: String, symbol: String)] = [
        "Smileys & Emotion": ("Smileys & Emotion", "face.smiling"),
        "People & Body": ("People", "hand.wave"),
        "Animals & Nature": ("Animals & Nature", "pawprint"),
        "Food & Drink": ("Food & Drink", "fork.knife"),
        "Travel & Places": ("Travel & Places", "car"),
        "Activities": ("Activities", "soccerball"),
        "Objects": ("Objects", "lightbulb"),
        "Symbols": ("Symbols", "heart"),
        "Flags": ("Flags", "flag"),
    ]

    private nonisolated static func readGroups() -> [EmojiGroup] {
        struct File: Decodable {
            struct Group: Decodable {
                let name: String
                let items: [Emoji]
            }
            let groups: [Group]
        }
        guard let url = Bundle.main.url(forResource: "emoji", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else {
            NSLog("GlassClip: emoji.json is missing from the app bundle")
            return []
        }
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 20, nil)
        let width = lineWidth("😀", font: font)
        return file.groups.map { group in
            let style = groupStyle[group.name] ?? (group.name, "circle")
            let items = group.items.filter { canDraw($0.e, font: font, singleWidth: width) }
            return EmojiGroup(id: group.name, title: style.title, symbol: style.symbol, items: items)
        }
    }

    /// Whether Apple Color Emoji draws this as one emoji (newer ones fall back to a placeholder box,
    /// and unsupported sequences come apart into several emoji).
    private nonisolated static func canDraw(_ emoji: String, font: CTFont, singleWidth: CGFloat) -> Bool {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: emoji, attributes: [.font: font]))
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        for run in runs {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let runFont = attributes[kCTFontAttributeName] as! CTFont?,
                  CTFontCopyPostScriptName(runFont) as String == "AppleColorEmoji" else { return false }
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            if glyphs.contains(0) { return false }
        }
        return CTLineGetTypographicBounds(line, nil, nil, nil) < singleWidth * 1.5
    }

    private nonisolated static func lineWidth(_ text: String, font: CTFont) -> CGFloat {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        return CTLineGetTypographicBounds(line, nil, nil, nil)
    }
}

/// A cell in the emoji grid. The ID is unique per section, since recent emoji repeat elsewhere.
struct EmojiCell: Identifiable, Hashable {
    let id: String
    let text: String
    let name: String
}

struct EmojiSection: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let cells: [EmojiCell]
}
