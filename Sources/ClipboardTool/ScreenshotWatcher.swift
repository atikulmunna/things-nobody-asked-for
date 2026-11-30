import AppKit

/// Watches the folder macOS saves screenshots to, and hands over each new one as PNG data.
///
/// This gives Windows' behaviour: a screenshot is saved and is also on the clipboard, ready to
/// paste. macOS writes the file only once its floating thumbnail goes away (after about five
/// seconds) unless the thumbnail is turned off, which `floatingThumbnail` can do.
@MainActor
final class ScreenshotWatcher: ObservableObject {
    /// PNG data of the new screenshot, and its file.
    var onScreenshot: ((Data, URL) -> Void)?

    /// The folder couldn't be read (macOS's Files & Folders permission was declined).
    @Published private(set) var accessDenied = false
    @Published private(set) var folder: URL = ScreenshotWatcher.currentFolder

    private var source: DispatchSourceFileSystemObject?
    private var known: Set<String> = []
    private var locationTimer: Timer?
    private var running = false

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "tif", "gif"]
    private static let screenCaptureAttribute = "com.apple.metadata:kMDItemIsScreenCapture"

    /// Where macOS saves screenshots (set in the Screenshot app's Options), else the Desktop.
    static var currentFolder: URL {
        if let override = ProcessInfo.processInfo.environment["GLASSCLIP_SCREENSHOT_DIR"] {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        if let path = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"), !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }

    /// macOS's own "Show Floating Thumbnail" setting.
    static var floatingThumbnail: Bool {
        get {
            CFPreferencesCopyAppValue("show-thumbnail" as CFString, "com.apple.screencapture" as CFString) as? Bool ?? true
        }
        set {
            CFPreferencesSetAppValue("show-thumbnail" as CFString, newValue as CFBoolean, "com.apple.screencapture" as CFString)
            CFPreferencesAppSynchronize("com.apple.screencapture" as CFString)
        }
    }

    func start() {
        guard !running else { return }
        running = true
        watch(Self.currentFolder)
        // The location can change in the Screenshot app; follow it.
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, Self.currentFolder != self.folder else { return }
                self.watch(Self.currentFolder)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        locationTimer = timer
    }

    func stop() {
        running = false
        locationTimer?.invalidate()
        locationTimer = nil
        source?.cancel()
        source = nil
    }

    // MARK: Private

    private func watch(_ folder: URL) {
        source?.cancel()
        source = nil
        self.folder = folder
        // Everything already there is old news.
        guard let names = listing(of: folder) else { return }
        known = names

        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scan() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }

    private func listing(of folder: URL) -> Set<String>? {
        do {
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            accessDenied = false
            return Set(names.filter { !$0.hasPrefix(".") })
        } catch {
            accessDenied = (error as NSError).code == NSFileReadNoPermissionError
            NSLog("GlassClip: can't read \(folder.path): \(error.localizedDescription)")
            return nil
        }
    }

    private func scan() {
        guard let names = listing(of: folder) else { return }
        let added = names.subtracting(known)
        known = names
        for name in added {
            let url = folder.appendingPathComponent(name)
            guard Self.imageExtensions.contains(url.pathExtension.lowercased()), Self.isScreenshot(url) else { continue }
            load(url, attempt: 0)
        }
    }

    /// Reads the screenshot once it is completely written, converting it to PNG if needed.
    private func load(_ url: URL, attempt: Int) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let png = Self.pngData(at: url)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let png {
                        self.onScreenshot?(png, url)
                    } else if attempt < 10 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.load(url, attempt: attempt + 1) }
                    }
                }
            }
        }
    }

    private nonisolated static func pngData(at url: URL) -> Data? {
        guard let data = try? Data(contentsOf: url), let rep = NSBitmapImageRep(data: data),
              rep.pixelsWide > 0 else { return nil }
        if url.pathExtension.lowercased() == "png" { return data }
        return rep.representation(using: .png, properties: [:])
    }

    /// macOS tags its screenshots (any language, any file name); other tools are recognised by name.
    private static func isScreenshot(_ url: URL) -> Bool {
        if getxattr(url.path, screenCaptureAttribute, nil, 0, 0, 0) > 0 { return true }
        let name = url.lastPathComponent
        return ["Screenshot", "Screen Shot", "CleanShot"].contains { name.hasPrefix($0) }
    }
}
