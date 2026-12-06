import AppKit
import CryptoKit

/// The clipboard history, newest first, saved under Application Support.
///
/// `history.json` holds the entries; binary pasteboard data sits next to it in `blobs/`. Both are
/// readable by this user only. Unless "Keep history when the Mac restarts" is on, the first launch
/// after the Mac restarts keeps only pinned entries, as Windows does. Quitting or updating macToys
/// keeps the history.
@MainActor
final class ClipStore: ObservableObject {
    @Published private(set) var items: [ClipItem] = []

    private let directory: URL
    private let blobsDirectory: URL
    private var indexURL: URL { directory.appendingPathComponent("history.json") }
    private let prefs: Prefs
    private let io = DispatchQueue(label: "GlassClip.store", qos: .utility)
    private var saveTask: Task<Void, Never>?

    init(directory: URL, prefs: Prefs) {
        self.directory = directory
        self.blobsDirectory = directory.appendingPathComponent("blobs", isDirectory: true)
        self.prefs = prefs
        let fm = FileManager.default
        try? fm.createDirectory(at: blobsDirectory, withIntermediateDirectories: true,
                                attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    // MARK: Loading and saving

    func load() {
        let restarted = Self.macRestartedSinceLastLoad(defaults: prefs.defaults)
        if let data = try? Data(contentsOf: indexURL),
           let saved = try? JSONDecoder().decode([ClipItem].self, from: data) {
            items = saved.filter { (prefs.persistHistory || $0.pinned || !restarted) && blobsExist(for: $0) }
            if items.count != saved.count { scheduleSave() }
        }
        // Remove data no entry refers to (deleted entries, or history not kept after a restart).
        let keep = Set(items.map(\.id.uuidString))
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: blobsDirectory.path)) ?? [] where !keep.contains(name) {
            try? fm.removeItem(at: blobsDirectory.appendingPathComponent(name))
        }
    }

    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        guard let data = try? JSONEncoder().encode(items) else { return }
        let url = indexURL
        io.async {
            try? data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    /// Writes the index before macToys quits.
    func prepareForQuit() {
        saveNow()
        io.sync {}
    }

    /// True on the first load after the Mac started up again. The boot time is remembered; before
    /// there is one (the first launch with this check), nothing counts as a restart.
    private static func macRestartedSinceLastLoad(defaults: UserDefaults) -> Bool {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &boot, &size, nil, 0) == 0 else { return false }
        let bootTime = Double(boot.tv_sec) + Double(boot.tv_usec) / 1_000_000
        let key = "lastBootTime"
        let previous = defaults.object(forKey: key) as? Double
        defaults.set(bootTime, forKey: key)
        // The clock can be nudged after startup: a few seconds' difference is the same boot.
        guard let previous else { return false }
        return abs(previous - bootTime) > 5
    }

    // MARK: Changes

    func add(_ capture: Capture) {
        let id = UUID()
        let directory = blobDirectory(for: id)
        io.async { [weak self] in
            guard let prepared = Self.prepare(capture, in: directory) else { return }
            Task { @MainActor in
                self?.insert(id: id, capture: capture, prepared: prepared)
            }
        }
    }

    /// Moves an entry to the top, as if it had just been copied again.
    func promote(_ item: ClipItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        var moved = items.remove(at: index)
        moved.date = Date()
        items.insert(moved, at: 0)
        scheduleSave()
    }

    func togglePin(_ item: ClipItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].pinned.toggle()
        trim()
        scheduleSave()
    }

    func delete(_ item: ClipItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        deleteBlobs(of: items.remove(at: index))
        scheduleSave()
    }

    /// Clears everything except pinned entries, like Windows' "Clear all".
    func clearUnpinned() {
        let removed = items.filter { !$0.pinned }
        items.removeAll { !$0.pinned }
        removed.forEach(deleteBlobs)
        scheduleSave()
    }

    /// Drops the oldest unpinned entries beyond the history limit.
    func trim(limit: Int? = nil) {
        let limit = limit ?? prefs.historyLimit
        var unpinned = 0
        var removed: [ClipItem] = []
        items.removeAll { item in
            guard !item.pinned else { return false }
            unpinned += 1
            guard unpinned > limit else { return false }
            removed.append(item)
            return true
        }
        guard !removed.isEmpty else { return }
        removed.forEach(deleteBlobs)
        scheduleSave()
    }

    // MARK: Pasteboard

    /// Puts an entry back on the clipboard. `plainText` drops formatting (and pastes file paths as text).
    func writeToPasteboard(_ item: ClipItem, plainText: Bool) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        switch item.kind {
        case .text:
            let entry = NSPasteboardItem()
            if !plainText {
                for type in item.blobTypes {
                    if let data = blobData(item, type: type) {
                        entry.setData(data, forType: NSPasteboard.PasteboardType(type))
                    }
                }
            }
            entry.setString(item.text, forType: .string)
            pasteboard.writeObjects([entry])
        case .image:
            guard let png = blobData(item, type: NSPasteboard.PasteboardType.png.rawValue) else { return }
            pasteboard.writeObjects([PasteboardImage.item(png: png)])
        case .files:
            if plainText {
                pasteboard.setString(item.text, forType: .string)
            } else {
                pasteboard.writeObjects((item.fileURLs ?? []) as [NSURL])
            }
        }
    }

    func blobURL(for item: ClipItem, type: String) -> URL? {
        guard let index = item.blobTypes.firstIndex(of: type) else { return nil }
        return blobDirectory(for: item.id).appendingPathComponent("\(index)")
    }

    // MARK: Private

    private struct Prepared {
        var blobTypes: [String]
        var imageSize: CGSize?
        var hash: String
    }

    private func insert(id: UUID, capture: Capture, prepared: Prepared) {
        var item = ClipItem(id: id, date: capture.date, kind: capture.kind, text: capture.text,
                            fileURLs: capture.fileURLs, blobTypes: prepared.blobTypes,
                            imageSize: prepared.imageSize, pinned: capture.pinned,
                            sourceBundleID: capture.sourceBundleID, sourceAppName: capture.sourceAppName,
                            hash: prepared.hash)
        // Copying the same thing again replaces the old entry (keeping its pin) instead of adding a duplicate.
        if let index = items.firstIndex(where: { $0.hash == prepared.hash }) {
            let old = items.remove(at: index)
            item.pinned = item.pinned || old.pinned
            deleteBlobs(of: old)
        }
        items.insert(item, at: 0)
        trim()
        scheduleSave()
    }

    /// Converts images to PNG, hashes the content and writes the blobs. Runs on the IO queue.
    private nonisolated static func prepare(_ capture: Capture, in directory: URL) -> Prepared? {
        var blobs = capture.blobs
        var imageSize: CGSize?
        let pngType = NSPasteboard.PasteboardType.png.rawValue
        if capture.kind == .image {
            guard let first = blobs.first, let rep = NSBitmapImageRep(data: first.data) else { return nil }
            imageSize = CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
            if first.type != pngType {
                guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
                blobs = [Capture.Blob(type: pngType, data: png)]
            }
        }

        var hasher = SHA256()
        hasher.update(data: Data(capture.kind.rawValue.utf8))
        if capture.kind == .image {
            hasher.update(data: blobs[0].data)
        } else {
            hasher.update(data: Data(capture.text.utf8))
        }
        let hash = hasher.finalize().map { String(format: "%02x", $0) }.joined()

        if !blobs.isEmpty {
            let fm = FileManager.default
            do {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                       attributes: [.posixPermissions: 0o700])
                for (index, blob) in blobs.enumerated() {
                    let url = directory.appendingPathComponent("\(index)")
                    try blob.data.write(to: url, options: .atomic)
                    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                }
            } catch {
                try? fm.removeItem(at: directory)
                return nil
            }
        }
        return Prepared(blobTypes: blobs.map(\.type), imageSize: imageSize, hash: hash)
    }

    private func blobDirectory(for id: UUID) -> URL {
        blobsDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func blobData(_ item: ClipItem, type: String) -> Data? {
        blobURL(for: item, type: type).flatMap { try? Data(contentsOf: $0) }
    }

    private func blobsExist(for item: ClipItem) -> Bool {
        item.blobTypes.indices.allSatisfy {
            FileManager.default.fileExists(atPath: blobDirectory(for: item.id).appendingPathComponent("\($0)").path)
        }
    }

    private func deleteBlobs(of item: ClipItem) {
        guard !item.blobTypes.isEmpty else { return }
        let directory = blobDirectory(for: item.id)
        io.async { try? FileManager.default.removeItem(at: directory) }
    }
}

/// An image for the pasteboard: PNG, plus TIFF made only if an app asks for it (TIFF is
/// uncompressed, tens of megabytes for a full-screen screenshot).
@MainActor
enum PasteboardImage {
    private static var provider: TIFFProvider?

    static func item(png: Data) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        let provider = TIFFProvider(png: png)
        item.setDataProvider(provider, forTypes: [.tiff])
        self.provider = provider
        return item
    }

    private final class TIFFProvider: NSObject, NSPasteboardItemDataProvider {
        let png: Data

        init(png: Data) {
            self.png = png
        }

        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                        provideDataForType type: NSPasteboard.PasteboardType) {
            guard type == .tiff, let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation else { return }
            item.setData(tiff, forType: .tiff)
        }
    }
}
