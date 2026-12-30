import Foundation

/// Moves files to the Trash and back. Files are never deleted outright; only Docker's build cache is, by
/// Docker itself (see `DockerCache`).
public struct Cleaner: Sendable {
    public struct Request: Sendable {
        public var url: URL
        public var bytes: Int64
        public var owners: [String]
        public init(url: URL, bytes: Int64, owners: [String] = []) {
            self.url = url
            self.bytes = bytes
            self.owners = owners
        }
    }

    public struct Moved: Sendable {
        public var original: URL
        public var trashed: URL
        public var bytes: Int64
    }

    public struct Failure: Sendable, Identifiable {
        public var url: URL
        public var reason: String
        /// macOS refused, rather than one of JunkDroid's own rules.
        public var isPermission = false
        public var id: URL { url }
    }

    public var policy: SafetyPolicy
    var running: @Sendable () -> [String]
    var openFiles: @Sendable () -> OpenFiles
    var trash: @Sendable (URL) throws -> URL

    public init(policy: SafetyPolicy, running: @escaping @Sendable () -> [String],
                openFiles: @escaping @Sendable () -> OpenFiles = { OpenFiles.now() },
                trash: @escaping @Sendable (URL) throws -> URL = Cleaner.moveToTrash) {
        self.policy = policy
        self.running = running
        self.openFiles = openFiles
        self.trash = trash
    }

    public static let moveToTrash: @Sendable (URL) throws -> URL = { url in
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        return result as URL
    }

    /// Checks one item against the rules again, then moves it to the Trash.
    public func clean(_ request: Request) -> Result<Moved, Failure> {
        if let reason = policy.refusal(for: request.url) { return .failure(Failure(url: request.url, reason: reason)) }
        if Self.isRunning(request.owners, among: running()) {
            return .failure(Failure(url: request.url, reason: "Its app is open"))
        }
        if let user = openFiles().user(of: request.url) {
            return .failure(Failure(url: request.url, reason: "In use by \(user)"))
        }
        do {
            let trashed = try trash(request.url)
            return .success(Moved(original: request.url, trashed: trashed, bytes: request.bytes))
        } catch {
            return .failure(Failure(url: request.url, reason: Self.explain(error), isPermission: Self.isPermission(error)))
        }
    }

    /// Puts items back where they were. Anything recreated since then is left alone.
    public func undo(_ moved: [Moved]) -> [Failure] {
        moved.reversed().compactMap { item in
            if access(item.original.path, F_OK) == 0 {
                return Failure(url: item.original, reason: "A new one was made since, so the old one stays in the Trash")
            }
            do {
                try FileManager.default.moveItem(at: item.trashed, to: item.original)
                return nil
            } catch {
                return Failure(url: item.original, reason: Self.explain(error), isPermission: Self.isPermission(error))
            }
        }
    }

    /// Whether any of `owners`, or a helper of theirs, is running.
    public static func isRunning(_ owners: [String], among running: [String]) -> Bool {
        let running = running.map { $0.lowercased() }
        return owners.map { $0.lowercased() }.contains { owner in
            running.contains { $0 == owner || $0.hasPrefix(owner + ".") }
        }
    }

    private static func isPermission(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, [NSFileWriteNoPermissionError, NSFileReadNoPermissionError].contains(error.code) { return true }
        if error.domain == NSPOSIXErrorDomain, [Int(EPERM), Int(EACCES)].contains(error.code) { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? Error { return isPermission(underlying) }
        return false
    }

    private static func explain(_ error: Error) -> String {
        isPermission(error) ? "macOS didn't allow it" : error.localizedDescription
    }
}
extension Cleaner.Failure: Error {}
