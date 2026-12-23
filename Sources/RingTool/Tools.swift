import AppKit
import CoreAudio

/// The inner wheel.
enum WheelTool: String, CaseIterable {
    case screenshot, keyboardLight, quitOthers, ejectDrives, lockScreen, emptyTrash, muteMic, muteSound // top to bottom
    /// The most the inner wheel holds.
    static let limit = 5
    @MainActor static var available: [WheelTool] { allCases.filter { $0 != .keyboardLight || KeyboardLight.shared.isAvailable } }

    var title: String {
        switch self { case .screenshot: "Screenshot"; case .keyboardLight: "Keyboard Light"; case .ejectDrives: "Eject Drives"; case .lockScreen: "Lock Screen"; case .quitOthers: "Quit Background Apps"
        case .emptyTrash: "Empty Trash"; case .muteMic: "Mute Microphone"; case .muteSound: "Mute Sound" }
    }
    /// What a click does right now.
    func label(lit: Bool) -> String { lit && self == .muteMic ? "Unmute Microphone" : lit && self == .muteSound ? "Unmute Sound" : title }
    private func symbol(lit: Bool) -> (name: String, size: CGFloat) {
        switch self { case .screenshot: ("camera.viewfinder", 36); case .keyboardLight: ("keyboard.fill", 30); case .ejectDrives: ("eject.fill", 32); case .lockScreen: ("lock.fill", 32); case .quitOthers: ("rectangle.on.rectangle.slash.fill", 29)
        case .emptyTrash: ("trash.fill", 31); case .muteMic: (lit ? "mic.slash.fill" : "mic.fill", 32); case .muteSound: (lit ? "speaker.slash.fill" : "speaker.wave.2.fill", 29) }
    }
    /// A single-colour glyph floating on the glass: white in dark mode, near black in light mode. The
    /// keyboard is dimmed while its light is off, and glows softly while it is on.
    func image(lit: Bool = false, dark: Bool = true) -> NSImage {
        let symbol = symbol(lit: lit), config = NSImage.SymbolConfiguration(pointSize: symbol.size, weight: .semibold)
        guard let glyph = NSImage(systemSymbolName: symbol.name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return NSImage() }
        let top = dark ? NSColor.white : NSColor(white: 0.2, alpha: 1), bottom = dark ? NSColor(white: 0.86, alpha: 1) : NSColor(white: 0.04, alpha: 1)
        let body = NSImage(size: glyph.size, flipped: false) { r in
            glyph.draw(in: r); NSGraphicsContext.current?.compositingOperation = .sourceIn; NSGradient(starting: top, ending: bottom)?.draw(in: r, angle: -90); return true
        }
        let isLight = self == .keyboardLight
        return NSImage(size: NSSize(width: 72, height: 72), flipped: false) { rect in
            let at = NSRect(x: rect.midX - glyph.size.width / 2, y: rect.midY - glyph.size.height / 2, width: glyph.size.width, height: glyph.size.height)
            func draw(_ shadow: NSColor, _ blur: CGFloat, _ y: CGFloat, _ alpha: CGFloat = 1) {
                NSGraphicsContext.saveGraphicsState(); let s = NSShadow(); s.shadowColor = shadow; s.shadowBlurRadius = blur; s.shadowOffset = NSSize(width: 0, height: y); s.set()
                body.draw(in: at, from: .zero, operation: .sourceOver, fraction: alpha); NSGraphicsContext.restoreGraphicsState()
            }
            if isLight, lit { draw(.white.withAlphaComponent(0.95), 13, 0); draw(.white.withAlphaComponent(0.8), 6, 0) }
            let alpha: CGFloat = isLight && !lit ? 0.62 : 1
            if dark { draw(.black.withAlphaComponent(0.6), 7, -1.5, alpha); draw(.black.withAlphaComponent(0.5), 1.5, -0.5, alpha) } else { draw(.white.withAlphaComponent(0.55), 3, -1, alpha) }
            return true
        }
    }

    @MainActor static func openScreenshot() { NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app"), configuration: .init()) }

    /// External drives and disk images that are mounted now.
    @MainActor static func externalDrives() -> [URL] {
        let keys: Set<URLResourceKey> = [.volumeIsInternalKey, .volumeIsEjectableKey, .volumeIsLocalKey]
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? []).filter {
            guard $0.path != "/", let v = try? $0.resourceValues(forKeys: keys), v.volumeIsLocal == true else { return false }
            return v.volumeIsInternal != true || v.volumeIsEjectable == true
        }
    }
    /// Ejects them the way Finder does. macOS refuses any drive that is still in use, and nothing is forced.
    @MainActor static func eject(_ drives: [URL]) async -> String {
        guard !drives.isEmpty else { return "No drives to eject" }
        var busy: [String] = []
        for drive in drives {
            // Ejecting one volume also takes any others on the same disk.
            guard drives.count == 1 || FileManager.default.fileExists(atPath: drive.path) else { continue }
            let name = drive.lastPathComponent
            do { try await FileManager.default.unmountVolume(at: drive, options: [.allPartitionsAndEjectDisk, .withoutUI]) } catch { if externalDrives().contains(drive) { busy.append(name) } }
        }
        if let first = busy.first { return busy.count == 1 ? "\(first) is in use" : "\(busy.count) drives are in use" }
        return drives.count == 1 ? "\(drives[0].lastPathComponent) ejected" : "Drives ejected"
    }
    /// Locks right away, like Control-Command-Q (private call; there is no public one).
    @MainActor static func lock() -> Bool {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY), let f = dlsym(lib, "SACLockScreenImmediate") else { return false }
        _ = unsafeBitCast(f, to: (@convention(c) () -> Int32).self)(); return true
    }

    /// Every open app except the one in front, Finder and this one. Menu bar apps are left alone.
    @MainActor static func backgroundApps() -> (apps: [NSRunningApplication], front: String?) {
        let front = NSWorkspace.shared.frontmostApplication
        return (NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0 != front && $0 != .current && $0.bundleIdentifier != "com.apple.finder" }, front?.localizedName)
    }
}

/// Mutes the microphone or speakers in use for every app, with the system's own mute switch.
struct AudioMute {
    static let mic = AudioMute(kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeInput), sound = AudioMute(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeOutput)
    private let selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope
    private init(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) { self.selector = selector; self.scope = scope }

    private static func read(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32? {
        var a = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain), v: UInt32 = 0, n = UInt32(4)
        return AudioObjectHasProperty(object, &a) && AudioObjectGetPropertyData(object, &a, 0, nil, &n, &v) == noErr ? v : nil
    }
    private var device: AudioObjectID? { Self.read(AudioObjectID(kAudioObjectSystemObject), selector, kAudioObjectPropertyScopeGlobal).flatMap { $0 == 0 ? nil : $0 } }
    var isMuted: Bool { device.flatMap { Self.read($0, kAudioDevicePropertyMute, scope) } == 1 }
    var isInUse: Bool { device.flatMap { Self.read($0, kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal) } == 1 }
    /// False if the device in use has no mute switch, or didn't take the change.
    func set(_ muted: Bool) -> Bool {
        guard let device else { return false }
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: scope, mElement: kAudioObjectPropertyElementMain), v: UInt32 = muted ? 1 : 0
        return AudioObjectHasProperty(device, &a) && AudioObjectSetPropertyData(device, &a, 0, nil, 4, &v) == noErr
    }
}

/// The Trash, through Finder; macOS asks once whether macToys may control it.
@MainActor
enum Trash {
    enum Failure: Error { case notAllowed, other }
    /// Runs one line of AppleScript in Finder; the self-test swaps it so no real Trash is touched.
    static var finder: (String) async throws -> String = { line in
        try await withCheckedThrowingContinuation { done in
            let p = Process(), out = Pipe(), err = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", "with timeout of 3600 seconds", "-e", "tell application \"Finder\" to \(line)", "-e", "end timeout"]; p.standardOutput = out; p.standardError = err
            p.terminationHandler = { p in
                let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), problem = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                if p.terminationStatus == 0 { done.resume(returning: text) } else { done.resume(throwing: problem.contains("-1743") ? Failure.notAllowed : Failure.other) }
            }
            do { try p.run() } catch { done.resume(throwing: Failure.other) }
        }
    }
    static func count() async throws -> Int { guard let n = Int(try await finder("return count of items of trash")) else { throw Failure.other }; return n }
    static func empty() async throws { _ = try await finder("empty trash") }
}

/// The built-in keyboard's backlight, through CoreBrightness (private; Control Center uses it too).
@MainActor
final class KeyboardLight {
    static let shared = KeyboardLight()
    private var client: NSObject?, id: UInt64 = 0
    private typealias Get = @convention(c) (NSObject, Selector, UInt64) -> Float
    private typealias Set = @convention(c) (NSObject, Selector, Float, UInt64) -> Bool
    private let getSel = NSSelectorFromString("brightnessForKeyboard:"), setSel = NSSelectorFromString("setBrightness:forKeyboard:"), idsSel = NSSelectorFromString("copyKeyboardBacklightIDs")

    private init() {
        dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)
        guard let c = (NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type)?.init(), c.responds(to: getSel), c.responds(to: setSel), c.responds(to: idsSel),
              let ids = c.perform(idsSel)?.takeRetainedValue() as? [NSNumber], let first = ids.first else { return }
        client = c; id = first.uint64Value
    }
    var isAvailable: Bool { client != nil }
    var level: Double {
        get { guard let client else { return 0 }; return Double(unsafeBitCast(client.method(for: getSel), to: Get.self)(client, getSel, id)) }
        set { guard let client else { return }; _ = unsafeBitCast(client.method(for: setSel), to: Set.self)(client, setSel, Float(min(1, max(0, newValue))), id) }
    }
}
