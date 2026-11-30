import AppKit
import Carbon.HIToolbox

/// A global keyboard shortcut: a virtual key code plus Carbon modifier flags.
struct KeyCombo: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32

    /// ⌃⌥V. Nothing in macOS uses it, and it needs no permission. (⇧⌘V is Markdown preview or Paste
    /// and Match Style in many apps; ⌥⌘Space and ⌘Space belong to Spotlight; fn can't be used in
    /// an app's shortcut without watching every keypress.)
    static let `default` = KeyCombo(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(controlKey | optionKey))
    /// ⌃⌥E (E for emoji), next to the clipboard's ⌃⌥V.
    static let defaultEmoji = KeyCombo(keyCode: UInt32(kVK_ANSI_E), modifiers: UInt32(controlKey | optionKey))

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// The shortcut typed in `event`, if it has a modifier other than Shift (or is a function key).
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        let hasRealModifier = modifiers & UInt32(cmdKey | optionKey | controlKey) != 0
        guard hasRealModifier || Self.functionKeys.contains(Int(event.keyCode)) else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: modifiers)
    }

    var displayString: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + Self.keyName(Int(keyCode))
    }

    var eventModifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        return flags
    }

    static func keyName(_ keyCode: Int) -> String {
        if let name = specialKeyNames[keyCode] { return name }
        return Keyboard.character(for: keyCode)?.uppercased() ?? "Key \(keyCode)"
    }

    private static let functionKeys: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    private static let specialKeyNames: [Int: String] = [
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_Escape: "⎋",
        kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑",
        kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]
}

/// macOS's own shortcuts that are handled before any app sees the keys.
enum SystemShortcuts {
    /// The macOS shortcut already using `combo`, if it's turned on: Spotlight's two by default.
    static func conflict(with combo: KeyCombo) -> String? {
        let hotKeys = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys")
        let space = UInt32(kVK_Space)
        let known: [(id: Int, name: String, combo: KeyCombo)] = [
            (64, "Show Spotlight search", KeyCombo(keyCode: space, modifiers: UInt32(cmdKey))),
            (65, "Show Finder search window", KeyCombo(keyCode: space, modifiers: UInt32(cmdKey | optionKey))),
        ]
        for shortcut in known {
            // A missing entry means macOS's default: on, with the usual keys.
            let entry = hotKeys?["\(shortcut.id)"] as? [String: Any]
            guard (entry?["enabled"] as? Bool) ?? true else { continue }
            var active = shortcut.combo
            if let parameters = (entry?["value"] as? [String: Any])?["parameters"] as? [Int], parameters.count == 3 {
                let flags = NSEvent.ModifierFlags(rawValue: UInt(parameters[2]))
                var modifiers: UInt32 = 0
                if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
                if flags.contains(.option) { modifiers |= UInt32(optionKey) }
                if flags.contains(.control) { modifiers |= UInt32(controlKey) }
                if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
                active = KeyCombo(keyCode: UInt32(parameters[1]), modifiers: modifiers)
            }
            if active == combo { return shortcut.name }
        }
        return nil
    }
}

enum Keyboard {
    /// The character a key types in the current ASCII-capable layout (so it still answers "v" when
    /// a non-Latin input source is selected).
    static func character(for keyCode: Int, carbonModifiers: UInt32 = 0) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let layoutData = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return layoutData.withUnsafeBytes { raw -> String? in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var deadKeyState: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            let status = UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay),
                                        (carbonModifiers >> 8) & 0xFF, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeyState,
                                        chars.count, &length, &chars)
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: chars, count: length)
        }
    }

    /// The key that types "v" while ⌘ is held, so the paste works on Dvorak, AZERTY and others.
    static func pasteKeyCode() -> CGKeyCode {
        for code in 0..<128 where character(for: code, carbonModifiers: UInt32(cmdKey)) == "v" {
            return CGKeyCode(code)
        }
        return CGKeyCode(kVK_ANSI_V)
    }
}

enum HotKeyAction: UInt32, CaseIterable {
    case clipboard = 1
    case emoji = 2
}

/// Registers the global shortcuts with Carbon's hot key API, which works without any permission.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()
    nonisolated static let signature: OSType = 0x4743_6C70  // 'GClp'

    var onPress: ((HotKeyAction) -> Void)?
    private var combos: [HotKeyAction: KeyCombo] = [:]
    private var refs: [HotKeyAction: EventHotKeyRef] = [:]
    private var handlerRef: EventHandlerRef?
    private var suspended = false

    /// Sets (or with nil, removes) the shortcut for an action. Returns false if macOS refused it.
    @discardableResult
    func set(_ combo: KeyCombo?, for action: HotKeyAction) -> Bool {
        combos[action] = combo
        unregister(action)
        guard !suspended else { return true }
        return register(action)
    }

    /// Frees every shortcut while one is being recorded, so it can be typed again.
    func suspend() {
        suspended = true
        HotKeyAction.allCases.forEach(unregister)
    }

    func resume() {
        suspended = false
        for action in HotKeyAction.allCases { register(action) }
    }

    @discardableResult
    private func register(_ action: HotKeyAction) -> Bool {
        guard let combo = combos[action] else { return true }
        installHandler()
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: action.rawValue)
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            NSLog("GlassClip: could not register \(combo.displayString)")
            return false
        }
        refs[action] = ref
        return true
    }

    private func unregister(_ action: HotKeyAction) {
        if let ref = refs.removeValue(forKey: action) { UnregisterEventHotKey(ref) }
    }

    private func installHandler() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            // Other macToys tools have their own hot keys in this process: leave those to them.
            guard status == noErr, id.signature == HotKeyCenter.signature, let action = HotKeyAction(rawValue: id.id) else {
                return OSStatus(eventNotHandledErr)
            }
            MainActor.assumeIsolated { HotKeyCenter.shared.onPress?(action) }
            return noErr
        }, 1, &spec, nil, &handlerRef)
    }
}
