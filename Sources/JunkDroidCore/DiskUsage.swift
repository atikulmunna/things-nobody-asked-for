import Darwin
import Foundation

/// Space an item takes on disk, and when anything in it last changed.
public struct DiskUsage: Sendable, Equatable {
    public var bytes: Int64 = 0
    public var newest: Date?
    /// macOS refused to let us read some of it, so `bytes` is too low.
    public var unreadable = false
    /// Something irreplaceable in it, such as "saved passwords".
    public var personal: String?

    public init(bytes: Int64 = 0, newest: Date? = nil, unreadable: Bool = false, personal: String? = nil) {
        self.bytes = bytes
        self.newest = newest
        self.unreadable = unreadable
        self.personal = personal
    }

    /// Adds up allocated blocks like `du`: never follows links or leaves the volume, and counts
    /// hard-linked files once.
    public static func measure(_ url: URL, lookingFor scope: PersonalData.Scope = .nothing) -> DiskUsage {
        var usage = DiskUsage()
        guard let path = strdup(url.path) else { return usage }
        defer { free(path) }
        let argv: [UnsafeMutablePointer<CChar>?] = [path, nil]
        guard let stream = fts_open(argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
            usage.unreadable = true
            return usage
        }
        defer { fts_close(stream) }

        var hardLinks = Set<UInt64>()
        var newest: Int = 0
        var personal: PersonalData.Find?
        while let entry = fts_read(stream) {
            if Task.isCancelled { break }
            let kind = Int32(entry.pointee.fts_info)
            if kind == FTS_DP { continue }
            if kind == FTS_DNR || kind == FTS_ERR || kind == FTS_NS {
                usage.unreadable = true
                continue
            }
            guard let stat = entry.pointee.fts_statp?.pointee else { continue }
            if scope != .nothing, kind == FTS_D || kind == FTS_F, let path = entry.pointee.fts_path {
                let name = String(cString: path + Int(entry.pointee.fts_pathlen) - Int(entry.pointee.fts_namelen))
                if let found = PersonalData.find(name, isFolder: kind == FTS_D, scope: scope), found < personal ?? .documents || personal == nil {
                    personal = found
                }
            }
            if kind != FTS_D, stat.st_nlink > 1, !hardLinks.insert(UInt64(stat.st_ino)).inserted { continue }
            usage.bytes += Int64(stat.st_blocks) * 512
            if kind == FTS_F, stat.st_mtimespec.tv_sec > newest,
               !String(cString: entry.pointee.fts_path).hasSuffix("/.DS_Store") {
                newest = stat.st_mtimespec.tv_sec
            }
        }
        usage.personal = personal?.label
        if newest > 0 { usage.newest = Date(timeIntervalSince1970: TimeInterval(newest)) }
        return usage
    }
}
