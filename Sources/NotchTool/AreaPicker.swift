import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The selection screen for Capture Area and Capture Text: the screen dims, you drag a clear,
/// rounded selection with its size beside it, and let go. Esc, or a click without dragging, cancels.
/// Every display gets one; the selection stays on the display where it started.
@MainActor
enum AreaPicker {
    private static var windows: [NSWindow] = []
    private static var finish: ((CGRect?) -> Void)?
    private static var keyMonitor: Any?
    /// Test aid: a selection already drawn (view points, y down), so previews need no mouse.
    static var preview: CGRect?

    /// Closes the selection screen without a selection.
    static func cancel() { finish?(nil) }

    /// The selected area in global AppKit coordinates (points, y up), or nil when cancelled.
    static func pick(hint: String, symbol: String) async -> CGRect? {
        guard finish == nil else { return nil }
        return await withCheckedContinuation { continuation in
            finish = { rect in
                close()
                continuation.resume(returning: rect)
            }
            for screen in NSScreen.screens {
                let window = PickerWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
                window.isOpaque = false
                window.backgroundColor = .clear
                window.level = .screenSaver
                window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                window.hasShadow = false
                window.animationBehavior = .none
                let frame = screen.frame
                let overlay = FirstClickHostingView(rootView: SelectionOverlay(hint: hint, symbol: symbol, preset: preview) { local in
                    // Local view points (y down) to global AppKit coordinates.
                    finish?(local.map { CGRect(x: frame.minX + $0.minX, y: frame.maxY - $0.maxY, width: $0.width, height: $0.height) })
                })
                window.contentView = CrosshairView(content: overlay)
                window.setFrame(frame, display: true)
                window.orderFrontRegardless()
                windows.append(window)
            }
            // The crosshair from the start: macOS shows only the active app's cursor, and macToys isn't
            // active yet the first time (the notch doesn't take the front), so it sets it from the background.
            Cursor.allowInBackground()
            NSCursor.crosshair.set()
            NSApp.activate()
            windows.first { $0.screen == NSScreen.main }?.makeKey()
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                if event.keyCode == 53 { finish?(nil); return nil } // Esc
                return event
            }
            // Keys go to the app in front, which the first time isn't macToys: Esc is also a hot key
            // while the selection screen is up, so it cancels whichever app has the keyboard.
            EscapeKey.start { finish?(nil) }
        }
    }

    private static func close() {
        finish = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        EscapeKey.stop()
        keyMonitor = nil
        windows.forEach { $0.orderOut(nil) }
        windows = []
        NSCursor.arrow.set()
    }
}

/// Holds the selection layer and keeps the crosshair up as the pointer moves, whether or not
/// macToys is the active app yet.
/// Takes the very first click. macToys isn't the active app on a first capture, and without this
/// macOS spends that click bringing it forward, so the first drag selected nothing.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class CrosshairView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    init(content: NSView) {
        super.init(frame: .zero)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor), content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor), content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseMoved(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseEntered(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseDragged(with event: NSEvent) { NSCursor.crosshair.set(); super.mouseDragged(with: event) }
}

/// Lets macToys set the pointer while another app is in front (a window-server connection setting,
/// private, as screenshot apps use). Without it the arrow stays until macToys becomes active.
@MainActor
enum Cursor {
    private static var allowed = false

    static func allowInBackground() {
        guard !allowed else { return }
        allowed = true
        typealias DefaultConnection = @convention(c) () -> Int32
        typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let connection = dlsym(skyLight, "_CGSDefaultConnection") ?? dlsym(skyLight, "SLSMainConnectionID"),
              let set = dlsym(skyLight, "CGSSetConnectionProperty") ?? dlsym(skyLight, "SLSSetConnectionProperty") else { return }
        let id = unsafeBitCast(connection, to: DefaultConnection.self)()
        _ = unsafeBitCast(set, to: SetProperty.self)(id, id, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }
}

private final class PickerWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// One display's dimmed layer with the selection cut out of it.
private struct SelectionOverlay: View {
    let hint: String
    let symbol: String
    let onDone: (CGRect?) -> Void

    @State private var start: CGPoint?
    @State private var current: CGPoint?

    init(hint: String, symbol: String, preset: CGRect?, onDone: @escaping (CGRect?) -> Void) {
        self.hint = hint
        self.symbol = symbol
        self.onDone = onDone
        _start = State(initialValue: preset?.origin)
        _current = State(initialValue: preset.map { CGPoint(x: $0.maxX, y: $0.maxY) })
    }

    private var selection: CGRect? {
        guard let start, let current else { return nil }
        return CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                      width: abs(current.x - start.x), height: abs(current.y - start.y))
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    var dim = Path(CGRect(origin: .zero, size: size))
                    if let selection, selection.width > 1, selection.height > 1 {
                        dim.addPath(Path(roundedRect: selection, cornerRadius: 6, style: .continuous))
                    }
                    context.fill(dim, with: .color(.black.opacity(0.38)), style: FillStyle(eoFill: true))
                }

                if let selection, selection.width > 1, selection.height > 1 {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.95), lineWidth: 1.5)
                        .shadow(color: .black.opacity(0.35), radius: 3)
                        .frame(width: selection.width, height: selection.height)
                        .offset(x: selection.minX, y: selection.minY)
                    sizeLabel(for: selection, in: geometry.size)
                } else {
                    hintPill
                        .frame(width: geometry.size.width)
                        .offset(y: max(60, geometry.size.height * 0.12))
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        if start == nil { start = value.startLocation }
                        current = value.location
                    }
                    .onEnded { _ in
                        let area = selection
                        start = nil
                        current = nil
                        // A click without a real drag cancels, as with macOS's own screenshots.
                        onDone(area.flatMap { $0.width >= 4 && $0.height >= 4 ? $0 : nil })
                    }
            )
        }
        .pointerStyle(.rectSelection)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    private var hintPill: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
            Text(hint)
                .font(.system(size: 13, weight: .medium))
            Text("esc")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .liquidGlass(in: Capsule(), darken: 0.25)
        .fixedSize()
    }

    /// "640 × 480" just under the selection, or inside it near the bottom of the screen.
    private func sizeLabel(for selection: CGRect, in size: CGSize) -> some View {
        let text = "\(Int(selection.width.rounded())) × \(Int(selection.height.rounded()))"
        let below = selection.maxY + 34 < size.height
        let y = below ? selection.maxY + 18 : selection.maxY - 18
        return Text(text)
            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .liquidGlass(in: Capsule(), darken: 0.3)
            .fixedSize()
            .position(x: min(max(selection.midX, 50), size.width - 50), y: y)
    }
}

/// Esc as a Carbon hot key (no permission needed), registered only while the selection screen is up.
@MainActor
enum EscapeKey {
    /// 'GNEs'. Other macToys tools have hot keys in this process; each handler leaves the others alone.
    nonisolated static let signature: OSType = 0x474E_4573
    private static var hotKey: EventHotKeyRef?
    private static var handler: EventHandlerRef?
    private static var action: (() -> Void)?

    static func start(_ onPress: @escaping () -> Void) {
        action = onPress
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var id = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                               nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                guard status == noErr, id.signature == EscapeKey.signature else { return OSStatus(eventNotHandledErr) }
                MainActor.assumeIsolated { EscapeKey.action?() }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        guard hotKey == nil else { return }
        var ref: EventHotKeyRef?
        if RegisterEventHotKey(UInt32(kVK_Escape), 0, EventHotKeyID(signature: signature, id: 1), GetApplicationEventTarget(), 0, &ref) == noErr {
            hotKey = ref
        } else {
            NSLog("Glass Notch: couldn't take Esc for the selection screen")
        }
    }

    /// Hands Esc back to every other app.
    static func stop() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        action = nil
    }

    /// For tests: whether Esc is taken right now.
    static var isActive: Bool { hotKey != nil }
}
