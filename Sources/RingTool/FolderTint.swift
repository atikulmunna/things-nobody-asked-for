import AppKit
import CryptoKit

/// macOS 26 colours a folder after its tag, but only Finder draws that: macOS hands every other app the
/// plain blue icon unless a symbol or colour was chosen in Finder's Customize Folder. So a folder that
/// is only tagged is drawn from a stand-in: a folder in macToys' temporary folder with the same
/// tags, the custom-icon flag Customize Folder sets, and the symbol of a special folder such as
/// Developer's hammer, and a file inside when the folder has something in it (macOS then shows a sheet
/// of paper peeking out). The pinned folder itself is never changed.
enum FolderTint {
    /// Special folders and their glyphs, each checked pixel for pixel against macOS's own icon.
    private static let symbols: [String: String] = {
        let home = NSHomeDirectory()
        var map = ["/Applications": "appstore", home: "house.fill"]
        for (name, symbol) in [("Developer", "hammer.fill"), ("Documents", "doc"), ("Downloads", "arrow.down.circle"),
                               ("Desktop", "menubar.dock.rectangle"), ("Movies", "film"), ("Music", "music"),
                               ("Pictures", "photo"), ("Public", "figure.walk.diamond"), ("Library", "building.columns.fill")] {
            map[home + "/" + name] = symbol
        }
        return map
    }()

    /// The folder's icon in its tag's colour, or nil when macOS's own icon is already right: not a
    /// folder, no coloured tag, or a symbol or picture chosen in Finder.
    static func icon(for path: String) -> NSImage? {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue,
              (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isPackageKey]).isPackage) != true,
              attribute(path, "com.apple.icon.folder#S") == nil,
              let tags = attribute(path, "com.apple.metadata:_kMDItemUserTags"), hasColour(tags) else { return nil }
        var info = attribute(path, "com.apple.FinderInfo") ?? []
        if info.count < 32 { info = [UInt8](repeating: 0, count: 32) }
        guard info[8] & 0x04 == 0 else { return nil } // a custom picture, which macOS draws itself
        info[8] |= 0x04
        let look = Array((symbols[path].map { #"{"sym":"\#($0)"}"# } ?? #"{"emoji":" "}"#).utf8)
        let full = hasContents(path)
        let key = SHA256.hash(data: Data(tags + look + [full ? 1 : 0])).prefix(8).map { String(format: "%02x", $0) }.joined()
        let standIn = FileManager.default.temporaryDirectory.appendingPathComponent("macToys folder icons/\(key)", isDirectory: true)
        if !FileManager.default.fileExists(atPath: standIn.path) {
            guard (try? FileManager.default.createDirectory(at: standIn, withIntermediateDirectories: true)) != nil else { return nil }
            for (name, bytes) in [("com.apple.metadata:_kMDItemUserTags", tags), ("com.apple.icon.folder#S", look), ("com.apple.FinderInfo", info)] {
                setxattr(standIn.path, name, bytes, bytes.count, 0, 0)
            }
            if full { FileManager.default.createFile(atPath: standIn.appendingPathComponent("item").path, contents: nil) }
        }
        return NSWorkspace.shared.icon(forFile: standIn.path)
    }

    /// Whether the folder has anything in it, without listing it (which could ask for access to Desktop,
    /// Documents or Downloads): an APFS folder's size is 64 bytes plus 32 per entry. Hidden files count too.
    static func hasContents(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && info.st_size > 64
    }

    /// A tag list (a property list of "Name\nColour" strings) with at least one coloured tag.
    private static func hasColour(_ tags: [UInt8]) -> Bool {
        guard let list = (try? PropertyListSerialization.propertyList(from: Data(tags), format: nil)) as? [String] else { return false }
        return list.contains { tag in tag.split(separator: "\n").last.flatMap { Int($0) }.map { (1...7).contains($0) } ?? false }
    }

    private static func attribute(_ path: String, _ name: String) -> [UInt8]? {
        let size = getxattr(path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        return getxattr(path, name, &bytes, size, 0, 0) == size ? bytes : nil
    }
}
