import Foundation
import JunkDroidCore

/// `open -n JunkDroid.app --args --self-test <report file>`: sends a dummy cache folder of its own to
/// the real Trash and takes it back out, then removes it. Touches nothing else.
enum SelfTest {
    static func run() -> String {
        let locations = Locations.live
        let folder = locations.library.appendingPathComponent("Caches/JunkDroidSelfTest-\(getpid())")
        let file = folder.appendingPathComponent("dummy")
        let files = FileManager.default
        defer { try? files.removeItem(at: folder) }
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: false)
            try Data("dummy".utf8).write(to: file)
        } catch { return "FAILED to make the dummy: \(error.localizedDescription)" }

        let cleaner = Cleaner(policy: SafetyPolicy(locations: locations, keep: []), running: { [] })
        switch cleaner.clean(.init(url: folder, bytes: 5)) {
        case .failure(let failure): return "FAILED to trash: \(failure.reason)"
        case .success(let moved):
            guard !files.fileExists(atPath: folder.path) else { return "FAILED: still in place after trashing" }
            let failures = cleaner.undo([moved])
            guard failures.isEmpty, files.fileExists(atPath: file.path) else {
                return "FAILED to undo: \(failures.first?.reason ?? "missing"). The dummy is at \(moved.trashed.path)"
            }
            return "OK: moved to \(moved.trashed.deletingLastPathComponent().path) and back"
        }
    }
}
