import AppKit

/// One entry in the clipboard history.
///
/// Text lives in the index itself. Anything larger or binary (rich text, images) is kept as
/// pasteboard data in `blobs/<id>/<n>`, where `n` is the index of its type in `blobTypes`.
struct ClipItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable {
        case text, image, files
    }

    let id: UUID
    var date: Date
    var kind: Kind
    /// Plain text; for files, their paths one per line; empty for images.
    var text: String
    var fileURLs: [URL]?
    var blobTypes: [String]
    /// Pixel size, for images.
    var imageSize: CGSize?
    var pinned: Bool
    var sourceBundleID: String?
    var sourceAppName: String?
    /// Content hash, used to fold repeated copies of the same thing into one entry.
    var hash: String

    /// The first few hundred characters, for display.
    var preview: String {
        let head = text.prefix(600).trimmingCharacters(in: .whitespacesAndNewlines)
        return head.replacingOccurrences(of: "\t", with: "    ")
    }

    var isLink: Bool {
        guard kind == .text else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf16.count < 2048, !trimmed.contains(where: \.isWhitespace),
              let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else { return false }
        return (scheme == "http" || scheme == "https") && url.host != nil
    }

    /// Several lines, some indented, with code punctuation: shown in a monospaced font.
    var looksLikeCode: Bool {
        guard kind == .text else { return false }
        let lines = text.prefix(2000).split(separator: "\n", omittingEmptySubsequences: true)
        guard lines.count >= 2 else { return false }
        let indented = lines.contains { $0.hasPrefix("  ") || $0.hasPrefix("\t") }
        let punctuation = text.prefix(2000).contains { "{}();=<>[]".contains($0) }
        return indented && punctuation
    }

    func matches(_ query: String) -> Bool {
        if text.localizedStandardContains(query) { return true }
        if sourceAppName?.localizedStandardContains(query) == true { return true }
        if kind == .image { return "image".localizedStandardContains(query) || "screenshot".localizedStandardContains(query) }
        return false
    }
}

/// What the pasteboard held when it changed, before it is stored.
struct Capture {
    struct Blob {
        var type: String
        var data: Data
    }

    var kind: ClipItem.Kind = .text
    var text = ""
    var fileURLs: [URL]?
    var blobs: [Blob] = []
    var sourceBundleID: String?
    var sourceAppName: String?
    var date = Date()
    var pinned = false
}

enum RelativeTime {
    static func string(for date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "Just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if seconds < 86_400, Calendar.current.isDateInToday(date) { return "\(Int(seconds / 3600)) hr ago" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

/// App icons by bundle ID, cached.
@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for bundleID: String?) -> NSImage? {
        guard let bundleID else { return nil }
        if let cached = cache[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = icon
        return icon
    }
}
