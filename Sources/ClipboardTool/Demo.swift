import AppKit
import ImageIO

/// Sample history for screenshots and UI work, kept apart from the real one.
///
///   GLASSCLIP_DEMO=1            sample items in a temporary folder; the real clipboard is never read
///   GLASSCLIP_DEMO_SCREENSHOT=<png>  with the demo, use this picture as the sample screenshot
///   GLASSCLIP_OPEN=1|emoji      open the panel (on the Emoji tab) at launch and keep it open
///   GLASSCLIP_SETTINGS=1        open Settings at launch
///   GLASSCLIP_APPEARANCE=light|dark
///   GLASSCLIP_SCREENSHOT_DIR=<folder>  watch this folder for screenshots instead of macOS's
///   GLASSCLIP_DATA_DIR=<folder>  the real app (clipboard, shortcut) with its history in <folder>, for testing
@MainActor
enum Demo {
    private static let environment = ProcessInfo.processInfo.environment

    static var isOn: Bool { environment["GLASSCLIP_DEMO"] != nil }
    static var dataDirectory: URL? { environment["GLASSCLIP_DATA_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } }
    /// Demo or test runs: separate settings, no first-launch window.
    static var isIsolated: Bool { isOn || dataDirectory != nil }
    static var opensPanel: PanelTab? {
        environment["GLASSCLIP_OPEN"].map { $0 == "emoji" ? .emoji : .clipboard }
    }
    /// GLASSCLIP_QUERY=<text>: typed into the search field when the demo opens the panel.
    static var query: String? { environment["GLASSCLIP_QUERY"] }
    static var opensSettings: Bool { environment["GLASSCLIP_SETTINGS"] != nil }

    static func applyAppearance() {
        switch environment["GLASSCLIP_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
    }

    /// A fresh, empty folder for the demo's history.
    static func prepareDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("GlassClip-demo", isDirectory: true)
        try? FileManager.default.removeItem(at: url)
        return url
    }

    static func seed(_ store: ClipStore, catalog: EmojiCatalog) {
        catalog.setRecents(["😂", "👍🏽", "❤️", "🎉", "🙏🏽", "🔥", "😊", "🚀", "✅", "👀", "🤝🏽", "😅"])
        let now = Date()
        func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }

        var samples: [Capture] = [
            Capture(kind: .text, text: "Best regards,\nAlex Morgan\nProduct Design · Northwind Studio",
                    sourceBundleID: "com.apple.mail", sourceAppName: "Mail", date: ago(60 * 30), pinned: true),
            Capture(kind: .files, text: "/System/Applications/Notes.app\n/System/Applications/Reminders.app",
                    fileURLs: [URL(fileURLWithPath: "/System/Applications/Notes.app"),
                               URL(fileURLWithPath: "/System/Applications/Reminders.app")],
                    sourceBundleID: "com.apple.finder", sourceAppName: "Finder", date: ago(180)),
        ]
        if let png = sampleImage() {
            samples.append(Capture(kind: .image, blobs: [Capture.Blob(type: NSPasteboard.PasteboardType.png.rawValue, data: png)],
                                   sourceBundleID: "com.apple.Preview", sourceAppName: "Preview", date: ago(52)))
        }
        samples += [
            Capture(kind: .text, text: """
                    GlassEffectContainer(spacing: 12) {
                        ForEach(items) { item in
                            ItemCard(item: item)
                                .glassEffect(.regular.interactive())
                        }
                    }
                    """,
                    sourceBundleID: "com.apple.dt.Xcode", sourceAppName: "Xcode", date: ago(24)),
            Capture(kind: .text, text: "https://developer.apple.com/design/human-interface-guidelines/materials",
                    sourceBundleID: "com.apple.Safari", sourceAppName: "Safari", date: ago(9)),
            Capture(kind: .text, text: "Meeting moved to Thursday at 4:30 — same room. Bring the Q3 numbers and the new onboarding mockups.",
                    sourceBundleID: "com.apple.Notes", sourceAppName: "Notes", date: ago(2)),
            Capture(kind: .text, text: "Sounds good, let’s ship it on Friday 🚀",
                    sourceBundleID: "com.apple.MobileSMS", sourceAppName: "Messages", date: ago(1)),
        ]
        if let png = environment["GLASSCLIP_DEMO_SCREENSHOT"].flatMap({ try? Data(contentsOf: URL(fileURLWithPath: $0)) }) ?? sampleImage(screenshot: true) {
            samples.append(Capture(kind: .image, blobs: [Capture.Blob(type: NSPasteboard.PasteboardType.png.rawValue, data: png)],
                                   sourceBundleID: "com.apple.screenshot.launcher", sourceAppName: "Screenshot", date: ago(0.2)))
        }
        // Captures are stored in order on one queue, so the last sample ends up on top.
        samples.forEach(store.add)
    }

    /// A downscaled macOS wallpaper, or a plain drawing if none is found.
    private static func sampleImage(screenshot: Bool = false) -> Data? {
        let folder = URL(fileURLWithPath: "/System/Library/Desktop Pictures")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let sorted = files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        for file in screenshot ? sorted.reversed() : sorted
        where ["heic", "jpg", "png"].contains(file.pathExtension.lowercased()) {
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceThumbnailMaxPixelSize: 1600,
                  ] as CFDictionary) else { continue }
            return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        }
        let image = NSImage(size: NSSize(width: 800, height: 500), flipped: false) { rect in
            NSColor.systemIndigo.setFill()
            rect.fill()
            NSColor.white.withAlphaComponent(0.85).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 160, dy: 110), xRadius: 40, yRadius: 40).fill()
            return true
        }
        return image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
    }
}
