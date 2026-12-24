import CoreGraphics
import Foundation

/// One clipboard history for all of macToys. While Clipboard History runs, it publishes its items
/// here and Glass Notch shows those, so copying, deleting or clearing in either place is the same
/// list. With Clipboard History off, `entries` is nil and Glass Notch keeps a list of its own.
@MainActor
public final class SharedClipboard: ObservableObject {
    public static let shared = SharedClipboard()

    public struct Entry: Identifiable, Equatable {
        public enum Content: Equatable {
            case text(String)
            /// The image's file (PNG) and its size in pixels.
            case image(URL, CGSize)
            case files([URL])
        }

        public let id: UUID
        public let content: Content
        public let date: Date
        /// The app it was copied from, when known.
        public let sourceBundleID: String?

        public init(id: UUID, content: Content, date: Date, sourceBundleID: String? = nil) {
            self.id = id
            self.content = content
            self.date = date
            self.sourceBundleID = sourceBundleID
        }
    }

    /// What Clipboard History does when an entry is used, deleted or the history cleared elsewhere.
    public struct Actions {
        /// Puts the entry back on the clipboard and moves it to the top.
        public var copy: (UUID) -> Void
        public var remove: (UUID) -> Void
        /// Clears everything that isn't pinned.
        public var clear: () -> Void

        public init(copy: @escaping (UUID) -> Void, remove: @escaping (UUID) -> Void, clear: @escaping () -> Void) {
            self.copy = copy
            self.remove = remove
            self.clear = clear
        }
    }

    /// Clipboard History's items, newest first; nil while it's off.
    @Published public private(set) var entries: [Entry]?
    public private(set) var actions: Actions?

    private init() {}

    public func connect(_ actions: Actions) {
        self.actions = actions
        if entries == nil { entries = [] }
    }

    public func update(_ entries: [Entry]) {
        guard actions != nil, entries != self.entries else { return }
        self.entries = entries
    }

    public func disconnect() {
        actions = nil
        entries = nil
    }
}
