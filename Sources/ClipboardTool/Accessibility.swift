import AppKit
import ApplicationServices

/// The parts that need Accessibility access: finding the text cursor and pressing ⌘V.
enum Accessibility {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Adds GlassClip to the Accessibility list and, the first time, shows the system prompt.
    static func requestTrust() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Types ⌘V into whichever app has keyboard focus.
    static func pressPaste() {
        let source = CGEventSource(stateID: .combinedSessionState)
        // Keep the user's own keystrokes from mixing into the synthetic ones.
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents], state: .eventSuppressionStateSuppressionInterval)
        let key = Keyboard.pasteKeyCode()
        // 0x08 is the left-⌘ device bit; a few apps look for it.
        let flags: CGEventFlags = [.maskCommand, CGEventFlags(rawValue: 0x08)]
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown)
            event?.flags = flags
            event?.post(tap: .cgSessionEventTap)
        }
    }

    /// Types text into whichever app has keyboard focus, without going through the clipboard.
    static func type(_ text: String) {
        let source = CGEventSource(stateID: .combinedSessionState)
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents], state: .eventSuppressionStateSuppressionInterval)
        // One event carries at most 20 UTF-16 units; emoji sequences are shorter, longer text is split.
        var chunk: [UniChar] = []
        func send() {
            guard !chunk.isEmpty else { return }
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: isDown)
                event?.flags = []
                event?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                event?.post(tap: .cgSessionEventTap)
            }
            chunk.removeAll()
        }
        for character in text {
            let units = Array(String(character).utf16)
            if chunk.count + units.count > 20 { send() }
            chunk += units
        }
        send()
    }

    /// Where the text cursor is in the focused app, in AppKit screen coordinates, when the app
    /// reports it. Native text views do; many web views and Electron apps don't.
    static func caretRect() -> CGRect? {
        guard isTrusted else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        guard let focused = element(system, kAXFocusedUIElementAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(focused, 0.25)

        var caret: CGRect?
        if let rangeValue = axValue(copy(focused, kAXSelectedTextRangeAttribute)) {
            var range = CFRange()
            if AXValueGetValue(rangeValue, .cfRange, &range) {
                caret = bounds(of: range, in: focused)
                // An empty selection at the end of the text often has no bounds; use the character before it.
                if caret == nil, range.length == 0, range.location > 0,
                   let previous = bounds(of: CFRange(location: range.location - 1, length: 1), in: focused) {
                    caret = CGRect(x: previous.maxX, y: previous.minY, width: 0, height: previous.height)
                }
            }
        }
        // Otherwise a small focused field (a search box, a one-line input) is a good enough anchor.
        if caret == nil, let frame = frame(of: focused), frame.height <= 80 {
            caret = frame
        }
        guard let caret else { return nil }
        return appKitRect(fromScreen: caret)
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

    private static func bounds(of range: CFRange, in element: AXUIElement) -> CGRect? {
        var range = range
        guard let rangeValue = AXValueCreate(.cfRange, &range) else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, kAXBoundsForRangeParameterizedAttribute as CFString, rangeValue, &result) == .success,
            let value = axValue(result) else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(value, .cgRect, &rect), rect.height > 0, rect.height < 400,
              rect.origin != .zero else { return nil }
        return rect
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let positionValue = axValue(copy(element, kAXPositionAttribute)),
              let sizeValue = axValue(copy(element, kAXSizeAttribute)) else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &origin), AXValueGetValue(sizeValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// Accessibility uses top-left screen coordinates; AppKit uses bottom-left.
    private static func appKitRect(fromScreen rect: CGRect) -> CGRect? {
        guard let primary = NSScreen.screens.first else { return nil }
        let converted = CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        let center = CGPoint(x: converted.midX, y: converted.midY)
        guard NSScreen.screens.contains(where: { $0.frame.insetBy(dx: -2, dy: -2).contains(center) }) else { return nil }
        return converted
    }
}
