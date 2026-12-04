import AppKit
import ApplicationServices

/// The window number behind an Accessibility window element. Private, but stable for over a decade
/// and used by every window manager on the Mac; there's a frame-matching fallback below.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

/// One window from the window server's list.
struct WindowInfo {
    let id: CGWindowID
    let pid: pid_t
    /// 0 for ordinary windows; floating panels, the Dock and menus sit higher.
    let layer: Int
    /// In global screen coordinates: origin at the top left of the main display, y downward.
    let bounds: CGRect
    let alpha: Double

    init?(_ entry: [String: Any]) {
        guard let number = entry[kCGWindowNumber as String] as? Int,
              let pid = entry[kCGWindowOwnerPID as String] as? Int,
              let boundsDictionary = entry[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: boundsDictionary as CFDictionary) else { return nil }
        id = CGWindowID(number)
        self.pid = pid_t(pid)
        layer = entry[kCGWindowLayer as String] as? Int ?? 0
        self.bounds = bounds
        alpha = entry[kCGWindowAlpha as String] as? Double ?? 1
    }
}

enum WindowList {
    /// The windows on screen now, front to back. About 0.1 ms, so it's fine at 60 Hz.
    static func onScreen() -> [WindowInfo] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap(WindowInfo.init)
    }

    /// One window, on screen or not (minimized, hidden, on another Space); nil once it's closed.
    static func info(_ id: CGWindowID) -> WindowInfo? {
        let values = UnsafeMutablePointer<UnsafeRawPointer?>.allocate(capacity: 1)
        defer { values.deallocate() }
        values[0] = UnsafeRawPointer(bitPattern: UInt(id))
        guard let array = CFArrayCreate(nil, values, 1, nil),
              let list = CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]] else { return nil }
        return list.first.flatMap(WindowInfo.init)
    }
}

/// The deprecated CGWindowListCreateImage, looked up at run time. Unlike ScreenCaptureKit, which
/// gives nothing for a window on another Space, it still pictures one. nil if macOS removes it.
enum LegacyCapture {
    private typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    private static let create: Create? = {
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
              let symbol = dlsym(handle, "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(symbol, to: Create.self)
    }()

    static var isAvailable: Bool { create != nil }

    /// The window alone, without its shadow, at the display's resolution.
    static func image(of id: CGWindowID) -> CGImage? {
        // CGRectNull, kCGWindowListOptionIncludingWindow, kCGWindowImageBoundsIgnoreFraming
        create?(.null, 1 << 3, id, 1 << 0)?.takeRetainedValue()
    }
}

enum Screens {
    /// Every display's frame in global coordinates (y down from the main display's top).
    static var globalFrames: [CGRect] {
        let height = NSScreen.screens.first?.frame.height ?? 0
        return NSScreen.screens.map { CGRect(x: $0.frame.minX, y: height - $0.frame.maxY, width: $0.frame.width, height: $0.frame.height) }
    }

    /// Converts global screen coordinates (y down from the main display's top) to AppKit's (y up).
    static func appKitRect(_ rect: CGRect) -> CGRect {
        let height = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The screen showing most of `rect` (AppKit coordinates).
    static func screen(for rect: CGRect) -> NSScreen? {
        NSScreen.screens.max { lhs, rhs in
            area(lhs.frame.intersection(rect)) < area(rhs.frame.intersection(rect))
        } ?? NSScreen.main
    }

    private static func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }
}

/// Accessibility calls on other apps' windows.
enum AXWindow {
    /// The window you're using: the focused window of the frontmost app.
    static func focused() -> (element: AXUIElement, pid: pid_t)? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        let pid = app.processIdentifier
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.3)
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            if let window = element(appElement, attribute) { return (window, pid) }
        }
        return nil
    }

    static func windowID(of element: AXUIElement, pid: pid_t) -> CGWindowID? {
        var id: CGWindowID = 0
        if _AXUIElementGetWindow(element, &id) == .success, id != 0 { return id }
        // Fallback: the app's window with the same frame.
        guard let frame = frame(of: element) else { return nil }
        let candidates = WindowList.onScreen().filter { $0.pid == pid && $0.layer == 0 }
        return candidates.first { $0.bounds.integral == frame.integral }?.id
    }

    /// The Accessibility element for a window number, searching the app's windows.
    static func element(for id: CGWindowID, pid: pid_t) -> AXUIElement? {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        guard let value = copy(appElement, kAXWindowsAttribute), let windows = value as? [AXUIElement] else { return nil }
        return windows.first { windowID(of: $0, pid: pid) == id }
    }

    static func title(of element: AXUIElement) -> String? {
        (copy(element, kAXTitleAttribute) as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func isMinimized(_ element: AXUIElement) -> Bool {
        (copy(element, kAXMinimizedAttribute) as? Bool) ?? false
    }

    /// Position (top left, global coordinates) and size.
    static func frame(of element: AXUIElement) -> CGRect? {
        guard let origin = position(of: element), let sizeValue = axValue(copy(element, kAXSizeAttribute)) else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(sizeValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    static func position(of element: AXUIElement) -> CGPoint? {
        guard let value = axValue(copy(element, kAXPositionAttribute)) else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value, .cgPoint, &point) ? point : nil
    }

    static func setPosition(_ point: CGPoint, of element: AXUIElement) {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return }
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
    }

    /// Makes the window's app active and the window its front, key window, as a click on it would.
    static func bringToFront(_ element: AXUIElement?, pid: pid_t) {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.3)
        let activated = AXUIElementSetAttributeValue(appElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success
        if let element {
            AXUIElementSetMessagingTimeout(element, 0.3)
            AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        }
        if !activated { NSRunningApplication(processIdentifier: pid)?.activate() }
    }

    // MARK: Private

    private static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = copy(element, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func axValue(_ value: CFTypeRef?) -> AXValue? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }
}
