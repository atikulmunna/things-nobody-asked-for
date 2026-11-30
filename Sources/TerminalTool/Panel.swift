import AppKit
import SwiftUI

enum PanelMetrics {
    static let headerHeight: CGFloat = 34
    /// Gap between the panel and the Xcode window's edges.
    static let inset: CGFloat = 8
    /// Concentric with the Xcode window's own corners.
    static let cornerRadius: CGFloat = 18
    /// Xcode's toolbar. Top and side panels start below it, so its buttons stay reachable.
    static let toolbarHeight: CGFloat = 52
    static let minimumHeight: CGFloat = 140
    static let minimumWidth: CGFloat = 280
    /// Room kept for Xcode's toolbar and a few lines of code above or below a bottom or top panel.
    static let reservedHeight: CGFloat = 130
    /// Room kept for the editor beside a left or right panel.
    static let reservedWidth: CGFloat = 240
}

/// Where the panel docks in the Xcode window: VS Code's Panel Position.
enum PanelPosition: String, CaseIterable, Identifiable {
    case bottom, top, left, right

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bottom: "Bottom"
        case .top: "Top"
        case .left: "Left"
        case .right: "Right"
        }
    }

    var symbol: String {
        switch self {
        case .bottom: "rectangle.bottomthird.inset.filled"
        case .top: "rectangle.topthird.inset.filled"
        case .left: "rectangle.leftthird.inset.filled"
        case .right: "rectangle.rightthird.inset.filled"
        }
    }

    /// A column along the side, sized by width; otherwise a strip sized by height.
    var isSide: Bool { self == .left || self == .right }

    /// The edge facing the editor, where the resize strip sits.
    var resizeEdge: NSCursor.FrameResizePosition {
        switch self {
        case .bottom: .top
        case .top: .bottom
        case .left: .right
        case .right: .left
        }
    }

    /// Chevron pointing the way the panel grows when maximised.
    var growSymbol: String {
        switch self {
        case .bottom: "chevron.up"
        case .top: "chevron.down"
        case .left: "chevron.right"
        case .right: "chevron.left"
        }
    }

    var shrinkSymbol: String {
        switch self {
        case .bottom: "chevron.down"
        case .top: "chevron.up"
        case .left: "chevron.left"
        case .right: "chevron.right"
        }
    }
}

/// A borderless panel that takes the keyboard without activating GlassTerm, so Xcode stays the
/// active app (its menu bar and title stay put) while you type in the terminal.
final class TerminalPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 900, height: 300),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        // No window-server shadow: it is traced from the glass's soft edge and showed as a second,
        // squarer outline around each corner. The glass rim marks the edge on its own.
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// ⌘B, ⌘R, ⌘U, ⌘. and ⇧⌘K still drive Xcode while the terminal has the keyboard.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, let action = Self.xcodeAction(for: event) {
            Xcode.perform(action)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private static func xcodeAction(for event: NSEvent) -> Xcode.Action? {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch (flags, event.charactersIgnoringModifiers?.lowercased() ?? "") {
        case ([.command], "b"): return .build
        case ([.command], "r"): return .run
        case ([.command], "u"): return .test
        case ([.command], "."): return .stop
        case ([.command, .shift], "k"): return .clean
        default: return nil
        }
    }
}

/// Shows where the panel will dock while you drag its tab bar.
final class DockPreviewWindow: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .floating
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSView()
        view.wantsLayer = true
        view.layer?.cornerRadius = PanelMetrics.cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.borderWidth = 2
        contentView = view
    }

    func show(at frame: NSRect, above panel: NSWindow) {
        let accent = NSColor.controlAccentColor
        contentView?.layer?.backgroundColor = accent.withAlphaComponent(0.16).cgColor
        contentView?.layer?.borderColor = accent.withAlphaComponent(0.75).cgColor
        if isVisible {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                animator().setFrame(frame, display: true)
            }
        } else {
            setFrame(frame, display: true)
            order(.above, relativeTo: panel.windowNumber)
        }
    }
}

/// Glass chrome and tab bar (SwiftUI) behind the terminal (AppKit), with a resize strip on the
/// edge that faces the editor.
final class PanelContentView: NSView {
    let resizeHandle = ResizeHandle()
    private let chrome: NSHostingView<PanelChrome>
    private let terminalHost = NSView()
    private weak var terminal: NSView?

    var position: PanelPosition = .bottom {
        didSet {
            resizeHandle.edge = position.resizeEdge
            placeResizeHandle()
        }
    }

    init(model: PanelModel) {
        chrome = FirstMouseHostingView(rootView: PanelChrome(model: model))
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 300))
        chrome.sizingOptions = []
        chrome.frame = bounds
        chrome.autoresizingMask = [.width, .height]
        addSubview(chrome)

        terminalHost.wantsLayer = true
        terminalHost.layer?.cornerRadius = PanelMetrics.cornerRadius
        terminalHost.layer?.cornerCurve = .continuous
        terminalHost.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        terminalHost.layer?.masksToBounds = true
        terminalHost.frame = NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - PanelMetrics.headerHeight)
        terminalHost.autoresizingMask = [.width, .height]
        addSubview(terminalHost)

        addSubview(resizeHandle)
        placeResizeHandle()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        placeResizeHandle()
    }

    private func placeResizeHandle() {
        let thickness: CGFloat = 6
        let r = PanelMetrics.cornerRadius
        resizeHandle.frame = switch position {
        case .bottom: NSRect(x: r, y: bounds.height - thickness, width: bounds.width - 2 * r, height: thickness)
        case .top: NSRect(x: r, y: 0, width: bounds.width - 2 * r, height: thickness)
        case .left: NSRect(x: bounds.width - thickness, y: r, width: thickness, height: bounds.height - 2 * r)
        case .right: NSRect(x: 0, y: r, width: thickness, height: bounds.height - 2 * r)
        }
    }

    func setBackground(_ color: NSColor) {
        terminalHost.layer?.backgroundColor = color.cgColor
    }

    /// Shows one tab's terminal, with a little breathing room around the text.
    func setTerminal(_ view: NSView?) {
        guard view !== terminal else { return }
        terminal?.removeFromSuperview()
        terminal = view
        guard let view else { return }
        var frame = terminalHost.bounds.insetBy(dx: 10, dy: 0)
        frame.origin.y += 6
        frame.size.height -= 6 + 2
        view.frame = frame
        view.autoresizingMask = [.width, .height]
        terminalHost.addSubview(view)
    }
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    /// The first click on a tab or button works even while Xcode has the keyboard.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The strip along the edge facing the editor that changes the panel's size, like VS Code's sash.
final class ResizeHandle: NSView {
    /// Called with how far the pointer has moved since the drag began, in screen points.
    var onDrag: ((CGPoint) -> Void)?
    var onBegin: (() -> Void)?
    var onEnd: (() -> Void)?
    var edge: NSCursor.FrameResizePosition = .top {
        didSet { cursor = NSCursor.frameResize(position: edge, directions: .all) }
    }
    private var start: NSPoint = .zero
    private var cursor = NSCursor.frameResize(position: .top, directions: .all)

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func cursorUpdate(with event: NSEvent) { cursor.set() }
    override func mouseEntered(with event: NSEvent) { cursor.set() }
    override func mouseExited(with event: NSEvent) { NSCursor.arrow.set() }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { return }
        start = NSEvent.mouseLocation
        onBegin?()
    }

    override func mouseDragged(with event: NSEvent) {
        cursor.set()
        let now = NSEvent.mouseLocation
        onDrag?(CGPoint(x: now.x - start.x, y: now.y - start.y))
    }

    override func mouseUp(with event: NSEvent) { onEnd?() }
}

// MARK: SwiftUI chrome

enum DockDrag {
    case changed, ended
}

@MainActor
final class PanelModel: ObservableObject {
    struct Tab: Identifiable, Equatable {
        let id: UUID
        var title: String
    }

    @Published var tabs: [Tab] = []
    @Published var selected: UUID?
    @Published var project = ""
    @Published var notice: String?
    @Published var maximized = false
    @Published var position: PanelPosition = .bottom

    var onSelect: (UUID) -> Void = { _ in }
    var onClose: (UUID) -> Void = { _ in }
    var onNew: () -> Void = {}
    var onHide: () -> Void = {}
    var onToggleMaximize: () -> Void = {}
    var onOpenNotice: () -> Void = {}
    var onMove: (PanelPosition) -> Void = { _ in }
    var onDockDrag: (DockDrag) -> Void = { _ in }
}

struct PanelChrome: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        VStack(spacing: 0) {
            header
                .frame(height: PanelMetrics.headerHeight)
            Color.clear   // the terminal (AppKit) sits here
        }
        .glassEffect(.regular, in: .rect(cornerRadius: PanelMetrics.cornerRadius, style: .continuous))
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "apple.terminal")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.tint)
                .padding(.leading, 4)
            HStack(spacing: 2) {
                ForEach(model.tabs) { tab in
                    TabChip(title: tab.title, isSelected: tab.id == model.selected,
                            onSelect: { model.onSelect(tab.id) },
                            onClose: { model.onClose(tab.id) })
                }
            }
            HeaderButton(symbol: "plus", help: "New Terminal (⌃⇧`)", action: model.onNew)
            // Empty tab-bar space: double-click maximises, as in VS Code.
            Color.clear
                .frame(minWidth: 8, maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture(count: 2, perform: model.onToggleMaximize)
                .layoutPriority(-2)   // after the project path, which gets its width first
            if let notice = model.notice {
                Button(action: model.onOpenNotice) {
                    Label(notice, systemImage: "exclamationmark.triangle.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .help("Open Privacy & Security › Automation")
                .layoutPriority(-1)
            }
            if !model.project.isEmpty {
                Label(model.project, systemImage: "folder")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(-1)   // the first thing to give way in a narrow side panel
                    .help(model.project)
            }
            PositionMenu(model: model)
            HeaderButton(symbol: model.maximized ? model.position.shrinkSymbol : model.position.growSymbol,
                         help: model.maximized ? "Restore Panel Size" : "Maximize Panel Size",
                         action: model.onToggleMaximize)
            HeaderButton(symbol: "xmark", help: "Hide Terminal (⌃`)", action: model.onHide)
        }
        .padding(.horizontal, 8)
        // Drag the tab bar towards an edge of the Xcode window to dock the panel there.
        .simultaneousGesture(
            DragGesture(minimumDistance: 10, coordinateSpace: .global)
                .onChanged { _ in model.onDockDrag(.changed) }
                .onEnded { _ in model.onDockDrag(.ended) }
        )
        .contextMenu {
            PositionItems(model: model)
            Divider()
            Button(model.maximized ? "Restore Panel Size" : "Maximize Panel Size", action: model.onToggleMaximize)
            Button("New Terminal", action: model.onNew)
            Button("Hide Terminal", action: model.onHide)
        }
    }
}

/// Panel Position ▸ Bottom / Top / Left / Right, with a check on the current one.
private struct PositionItems: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        Section("Panel Position") {
            ForEach(PanelPosition.allCases) { position in
                Toggle(isOn: Binding(get: { model.position == position }, set: { _ in model.onMove(position) })) {
                    Label(position.title, systemImage: position.symbol)
                }
            }
        }
    }
}

private struct PositionMenu: View {
    @ObservedObject var model: PanelModel
    @State private var hovering = false

    var body: some View {
        Menu {
            PositionItems(model: model)
        } label: {
            Image(systemName: model.position.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hovering ? .primary : .secondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.primary.opacity(hovering ? 0.08 : 0)))
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Panel Position")
        .onHover { hovering = $0 }
    }
}

private struct TabChip: View {
    let title: String
    let isSelected: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .lineLimit(1)
                .frame(maxWidth: 180)
            if hovering || isSelected {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Kill Terminal")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, hovering || isSelected ? 5 : 10)
        .frame(height: 24)
        .background {
            Capsule().fill(isSelected ? Color.primary.opacity(0.10) : hovering ? Color.primary.opacity(0.05) : .clear)
        }
        .overlay(alignment: .bottom) {
            if isSelected {
                Capsule().fill(.tint).frame(width: 14, height: 2).offset(y: 1)
            }
        }
        .contentShape(Capsule())
        .onTapGesture(perform: onSelect)
        .onHover { hovering = $0 }
    }
}

private struct HeaderButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hovering ? .primary : .secondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.primary.opacity(hovering ? 0.08 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering = $0 }
    }
}
