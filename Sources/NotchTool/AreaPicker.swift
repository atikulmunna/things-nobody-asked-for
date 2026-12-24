import AppKit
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
                window.contentView = NSHostingView(rootView: SelectionOverlay(hint: hint, symbol: symbol, preset: preview) { local in
                    // Local view points (y down) to global AppKit coordinates.
                    finish?(local.map { CGRect(x: frame.minX + $0.minX, y: frame.maxY - $0.maxY, width: $0.width, height: $0.height) })
                })
                window.setFrame(frame, display: true)
                window.orderFrontRegardless()
                windows.append(window)
            }
            NSApp.activate()
            windows.first { $0.screen == NSScreen.main }?.makeKey()
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                if event.keyCode == 53 { finish?(nil); return nil } // Esc
                return event
            }
        }
    }

    private static func close() {
        finish = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        windows.forEach { $0.orderOut(nil) }
        windows = []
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
