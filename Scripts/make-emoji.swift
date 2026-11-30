// Builds Resources/emoji.json from Unicode's emoji list and CLDR's English search keywords.
// Run from the project root:  swift Scripts/make-emoji.swift [folder]
// With a folder, reads emoji-test.txt, annotations.json and derived.json from it instead of downloading.
//
// Sources (Unicode License v3): https://unicode.org/Public/emoji/latest/emoji-test.txt and the
// cldr-json annotations / annotationsDerived for "en". The app hides emoji this Mac can't draw.
import Foundation

let sources = [
    "emoji-test.txt": "https://unicode.org/Public/emoji/latest/emoji-test.txt",
    "annotations.json": "https://raw.githubusercontent.com/unicode-org/cldr-json/main/cldr-json/cldr-annotations-full/annotations/en/annotations.json",
    "derived.json": "https://raw.githubusercontent.com/unicode-org/cldr-json/main/cldr-json/cldr-annotations-derived-full/annotationsDerived/en/annotations.json",
]

func load(_ name: String) throws -> Data {
    if CommandLine.arguments.count > 1 {
        return try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name))
    }
    return try Data(contentsOf: URL(string: sources[name]!)!)
}

let skinTones: ClosedRange<UInt32> = 0x1F3FB...0x1F3FF

func strippedVariationSelectors(_ text: String) -> String {
    String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.value != 0xFE0F }))
}

/// CLDR keywords, keyed by emoji without U+FE0F.
var keywords: [String: [String]] = [:]
for (file, root) in [("annotations.json", "annotations"), ("derived.json", "annotationsDerived")] {
    let json = try JSONSerialization.jsonObject(with: load(file)) as! [String: Any]
    let entries = (json[root] as! [String: Any])["annotations"] as! [String: [String: [String]]]
    for (emoji, entry) in entries {
        keywords[strippedVariationSelectors(emoji), default: []] += entry["default"] ?? []
    }
}

struct Emoji {
    var emoji: String
    var name: String
    var tones: [String?] = Array(repeating: nil, count: 5)
}

struct Group {
    var name: String
    var emoji: [Emoji] = []
}

var groups: [Group] = []
var baseIndex: [String: (group: Int, index: Int)] = [:]
var version = "?"
let text = String(decoding: try load("emoji-test.txt"), as: UTF8.self)

for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
    if line.hasPrefix("# Version:") {
        version = line.dropFirst("# Version:".count).trimmingCharacters(in: .whitespaces)
        continue
    }
    if line.hasPrefix("# group:") {
        let name = line.dropFirst("# group:".count).trimmingCharacters(in: .whitespaces)
        groups.append(Group(name: name))
        continue
    }
    guard !line.hasPrefix("#"), let semicolon = line.firstIndex(of: ";"), let hash = line.firstIndex(of: "#"),
          line[line.index(after: semicolon)..<hash].trimmingCharacters(in: .whitespaces) == "fully-qualified",
          groups.last?.name != "Component" else { continue }

    let scalars = line[..<semicolon].split(separator: " ").compactMap { UInt32($0, radix: 16) }.compactMap(Unicode.Scalar.init)
    let emoji = String(String.UnicodeScalarView(scalars))
    // "# 😀 E1.0 grinning face"
    let comment = line[line.index(after: hash)...].trimmingCharacters(in: .whitespaces)
    let parts = comment.split(separator: " ", maxSplits: 2)
    guard parts.count == 3 else { continue }
    let name = String(parts[2])

    let tones = Set(scalars.map(\.value).filter(skinTones.contains))
    if !tones.isEmpty {
        // A skin tone variant: keep it on its base emoji when the whole sequence uses one tone.
        guard tones.count == 1 else { continue }
        let base = strippedVariationSelectors(String(String.UnicodeScalarView(scalars.filter { !skinTones.contains($0.value) })))
        if let position = baseIndex[base] {
            groups[position.group].emoji[position.index].tones[Int(tones.first! - skinTones.lowerBound)] = emoji
        }
        continue
    }
    groups[groups.count - 1].emoji.append(Emoji(emoji: emoji, name: name))
    baseIndex[strippedVariationSelectors(emoji)] = (groups.count - 1, groups[groups.count - 1].emoji.count - 1)
}

var output: [[String: Any]] = []
var total = 0
for group in groups where !group.emoji.isEmpty {
    let items: [[String: Any]] = group.emoji.map { item in
        var entry: [String: Any] = ["e": item.emoji, "n": item.name]
        let nameWords = Set(item.name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        var seen = Set<String>()
        let extra = (keywords[strippedVariationSelectors(item.emoji)] ?? [])
            .map { $0.lowercased() }
            .filter { !nameWords.contains($0) && $0 != item.name.lowercased() && seen.insert($0).inserted }
        if !extra.isEmpty { entry["k"] = extra.joined(separator: " | ") }
        if item.tones.allSatisfy({ $0 != nil }) { entry["s"] = item.tones.compactMap { $0 } }
        return entry
    }
    total += items.count
    output.append(["name": group.name, "items": items])
}

let data = try JSONSerialization.data(withJSONObject: ["version": version, "groups": output], options: [.sortedKeys])
try data.write(to: URL(fileURLWithPath: "Resources/emoji.json"))
print("Wrote Resources/emoji.json: Emoji \(version), \(total) emoji in \(output.count) groups, \(data.count / 1024) KB")
