import AppKit
import Carbon.HIToolbox

enum HotKeyAction: UInt32, CaseIterable {
    /// ⌃` shows, focuses or hides the terminal, as in VS Code.
    case toggle = 1
    /// ⌃⇧` opens another terminal.
    case newTerminal = 2

    var keyCode: UInt32 { UInt32(kVK_ANSI_Grave) }

    var modifiers: UInt32 {
        switch self {
        case .toggle: UInt32(controlKey)
        case .newTerminal: UInt32(controlKey | shiftKey)
        }
    }
}

/// Carbon hot keys (no permission needed). They are registered only while Xcode is frontmost,
/// so ⌃` still reaches VS Code and every other app.
@MainActor
final class HotKeys {
    static let shared = HotKeys()
    nonisolated static let signature: OSType = 0x4754_726D  // 'GTrm'

    var onPress: ((HotKeyAction) -> Void)?
    private var refs: [HotKeyAction: EventHotKeyRef] = [:]
    private var handlerRef: EventHandlerRef?

    var isEnabled = false {
        didSet {
            guard isEnabled != oldValue else { return }
            if isEnabled { HotKeyAction.allCases.forEach(register) } else { HotKeyAction.allCases.forEach(unregister) }
        }
    }

    private func register(_ action: HotKeyAction) {
        installHandler()
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: action.rawValue)
        let status = RegisterEventHotKey(action.keyCode, action.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref { refs[action] = ref } else { NSLog("GlassTerm: could not register hot key \(action)") }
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
            guard status == noErr, id.signature == HotKeys.signature, let action = HotKeyAction(rawValue: id.id) else {
                return OSStatus(eventNotHandledErr)
            }
            MainActor.assumeIsolated { HotKeys.shared.onPress?(action) }
            return noErr
        }, 1, &spec, nil, &handlerRef)
    }
}
