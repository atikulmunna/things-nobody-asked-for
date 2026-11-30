import AppKit

/// One of Xcode's windows, as the window server reports it.
struct XcodeWindow: Equatable {
    let id: CGWindowID
    /// In Cocoa screen coordinates (origin at the bottom left of the main screen).
    let frame: NSRect
}

/// Reads Xcode's window frames from the window server. This needs no permission: only window
/// titles need Screen Recording, and GlassTerm doesn't read them.
enum WindowList {
    /// Xcode windows smaller than this are popovers, completion lists or small alerts.
    private static let minimumSize = CGSize(width: 560, height: 360)

    /// Xcode's frontmost large on-screen window. A scan of every on-screen window takes about
    /// 0.1 ms, less than looking one window up by number.
    static func frontWindow(of pid: pid_t) -> XcodeWindow? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in list where info[kCGWindowOwnerPID as String] as? pid_t == pid {
            guard info[kCGWindowLayer as String] as? Int == 0, let window = parse(info),
                  window.frame.width >= minimumSize.width, window.frame.height >= minimumSize.height else { continue }
            return window
        }
        return nil
    }

    private static func parse(_ info: [String: Any]) -> XcodeWindow? {
        guard let number = info[kCGWindowNumber as String] as? NSNumber,
              let boundsValue = info[kCGWindowBounds as String],
              let bounds = CGRect(dictionaryRepresentation: boundsValue as! CFDictionary),
              (info[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
        // The window server's origin is the top left of the main screen, with y growing downwards.
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        let frame = NSRect(x: bounds.minX, y: mainHeight - bounds.maxY, width: bounds.width, height: bounds.height)
        return XcodeWindow(id: CGWindowID(number.uint32Value), frame: frame)
    }
}

/// Talks to Xcode with Apple events (Privacy & Security › Automation › GlassTerm › Xcode).
enum Xcode {
    static let bundleID = "com.apple.dt.Xcode"

    /// Whether Xcode is the frontmost app. `NSRunningApplication.isActive` can lag behind (it read
    /// false right after GlassTerm launched with Xcode in front), so ask NSWorkspace.
    static func isFrontmost(_ app: NSRunningApplication) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    }

    static var running: NSRunningApplication? {
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == bundleID { return front }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    enum Lookup {
        /// Window number → path of the document it shows ("" for windows without one).
        case windows([CGWindowID: String])
        case notAuthorized
        case failed(String)
    }

    /// Asks Xcode which document each of its windows shows. A scripting window's id is its window
    /// number, the same number the window server uses.
    static func documentPaths(completion: @escaping @MainActor (Lookup) -> Void) {
        let script = """
        if application id "\(bundleID)" is running then
            tell application id "\(bundleID)"
                with timeout of 4 seconds
                    set out to ""
                    repeat with w in windows
                        set p to ""
                        try
                            set d to document of w
                            if d is not missing value then set p to path of d
                        end try
                        set out to out & ((id of w) as text) & tab & p & linefeed
                    end repeat
                    return out
                end timeout
            end tell
        end if
        """
        run(script) { result in
            switch result {
            case .success(let output):
                var windows: [CGWindowID: String] = [:]
                for line in output.split(separator: "\n") {
                    let fields = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
                    guard let id = fields.first.flatMap({ CGWindowID($0) }) else { continue }
                    windows[id] = fields.count > 1 ? String(fields[1]) : ""
                }
                completion(.windows(windows))
            case .failure(let error):
                completion(error.isNotAuthorized ? .notAuthorized : .failed(error.message))
            }
        }
    }

    enum Action: String {
        case build, run, test, stop, clean
    }

    /// Runs a scheme action on the active workspace, as ⌘B, ⌘R, ⌘U, ⌘. and ⇧⌘K do in Xcode.
    static func perform(_ action: Action) {
        let script = """
        if application id "\(bundleID)" is running then
            tell application id "\(bundleID)"
                \(action.rawValue) active workspace document
            end tell
        end if
        """
        run(script) { result in
            if case .failure(let error) = result { Log.trace("Xcode \(action.rawValue) failed: \(error.message)") }
        }
    }

    /// The folder a terminal should start in for a document Xcode has open.
    static func projectDirectory(forDocumentPath path: String) -> URL? {
        guard !path.isEmpty else { return nil }
        let components = (path as NSString).pathComponents
        // Foo.xcodeproj, Foo.xcworkspace or Foo.xcodeproj/project.xcworkspace → the folder holding it.
        let bundles = [".xcodeproj", ".xcworkspace", ".playground", ".swiftpm"]
        if let index = components.firstIndex(where: { part in bundles.contains { part.hasSuffix($0) } }) {
            return URL(fileURLWithPath: NSString.path(withComponents: Array(components[..<index])), isDirectory: true)
        }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
            return URL(fileURLWithPath: path, isDirectory: true)   // a Swift package opened as a folder
        }
        return URL(fileURLWithPath: path).deletingLastPathComponent()   // Package.swift or a lone file
    }

    // MARK: osascript

    struct ScriptError: Error {
        let status: Int32
        let message: String
        /// -1743: the user said no (or hasn't been asked yet) under Automation.
        var isNotAuthorized: Bool { message.contains("-1743") }
    }

    private static let queue = DispatchQueue(label: "GlassTerm.osascript")

    /// Runs AppleScript in osascript on a background queue: an Apple event waits for Xcode, which can
    /// be busy indexing or building, and must never freeze the panel.
    private static func run(_ script: String, completion: @escaping @MainActor (Result<String, ScriptError>) -> Void) {
        queue.async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            let out = Pipe(), err = Pipe()
            process.standardOutput = out
            process.standardError = err
            let result: Result<String, ScriptError>
            do {
                try process.run()
                let output = out.fileHandleForReading.readDataToEndOfFile()
                let errors = err.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                if process.terminationStatus == 0 {
                    result = .success(String(decoding: output, as: UTF8.self).trimmingCharacters(in: .newlines))
                } else {
                    result = .failure(ScriptError(status: process.terminationStatus,
                                                  message: String(decoding: errors, as: UTF8.self)))
                }
            } catch {
                result = .failure(ScriptError(status: -1, message: error.localizedDescription))
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
        }
    }
}

enum Log {
    static let enabled = ProcessInfo.processInfo.environment["GLASSTERM_TRACE"] == "1"

    static func trace(_ message: @autoclosure () -> String) {
        guard enabled else { return }
        FileHandle.standardError.write(Data("GlassTerm: \(message())\n".utf8))
    }
}
