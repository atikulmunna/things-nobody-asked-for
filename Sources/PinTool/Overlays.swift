import AppKit
import QuartzCore

/// A borderless, see-through panel that never takes focus from the app you're using.
final class OverlayPanel: NSPanel {
    init(level: NSWindow.Level) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovable = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        // Stays on the Space where it was put (the pinned window's), and can join full-screen Spaces.
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct BorderStyle: Equatable {
    var width: CGFloat
    var color: NSColor
    var topRadius: CGFloat
    var bottomRadius: CGFloat
}

/// The coloured frame drawn just outside a pinned window.
final class BorderView: NSView {
    /// How far the border reaches under the window's edge, so no gap shows at the rounded corners.
    static let overlap: CGFloat = 1

    var style = BorderStyle(width: 4, color: .controlAccentColor, topRadius: 12, bottomRadius: 12) {
        didSet { if style != oldValue { needsLayout = true } }
    }
    private let shape = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        shape.fillRule = .evenOdd
        layer?.addSublayer(shape)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.frame = bounds
        let width = style.width
        let inner = bounds.insetBy(dx: width - Self.overlap, dy: width - Self.overlap)
        let path = CGMutablePath()
        path.addPath(Self.roundedRect(bounds, top: style.topRadius > 0 ? style.topRadius + width : 0,
                                      bottom: style.bottomRadius > 0 ? style.bottomRadius + width : 0))
        path.addPath(Self.roundedRect(inner, top: max(style.topRadius - Self.overlap, 0),
                                      bottom: max(style.bottomRadius - Self.overlap, 0)))
        shape.path = path
        shape.fillColor = style.color.cgColor
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }

    /// A rectangle with one radius for its top corners and another for its bottom ones (AppKit's y-up).
    static func roundedRect(_ rect: CGRect, top: CGFloat, bottom: CGFloat) -> CGPath {
        let top = min(top, rect.width / 2, rect.height / 2)
        let bottom = min(bottom, rect.width / 2, rect.height / 2)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX + bottom, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: bottom)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: top)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: top)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: bottom)
        path.closeSubpath()
        return path
    }
}

/// Shows the live capture of a pinned window in its place while you work in other windows.
final class MirrorView: NSView {
    var onMouseDown: ((NSEvent) -> Void)?
    var onMouseDragged: ((NSEvent) -> Void)?
    var onMouseUp: ((NSEvent) -> Void)?
    var onScroll: ((NSEvent) -> Void)?

    /// The window's corner radius: the capture is opaque, so the live view is cut to the window's shape.
    var cornerRadius: CGFloat = 16 {
        didSet { if cornerRadius != oldValue { needsLayout = true } }
    }
    /// How far the drawn window sits inside its frame (the panel's bounds).
    var contentInsets = NSEdgeInsetsZero {
        didSet { needsLayout = true }
    }

    private let imageLayer = CALayer()
    private let shapeMask = CAShapeLayer()
    /// The part of the screen the current image shows (global coordinates, y down).
    private var area: CGRect?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        imageLayer.contentsGravity = .resize
        imageLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "frame": NSNull()]
        layer?.addSublayer(imageLayer)
        layer?.mask = shapeMask
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shapeMask.frame = bounds
        // The view isn't flipped: the top inset comes off maxY.
        let drawn = CGRect(x: bounds.minX + contentInsets.left, y: bounds.minY + contentInsets.bottom,
                           width: bounds.width - contentInsets.left - contentInsets.right,
                           height: bounds.height - contentInsets.top - contentInsets.bottom)
        shapeMask.path = BorderView.roundedRect(drawn, top: cornerRadius, bottom: cornerRadius)
        CATransaction.commit()
        placeImage()
        window?.invalidateShadow()
    }

    func show(_ frame: WindowStream.Frame) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = frame.surface
        area = frame.area
        placeImage()
        CATransaction.commit()
    }

    /// A still picture of the window (from LegacyCapture, while it's on another Space); `area` is
    /// the window's frame in global coordinates.
    func show(image: CGImage, area: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = image
        self.area = area
        placeImage()
        CATransaction.commit()
    }

    /// Lines the captured area up with the screen, so the window in it sits exactly under the panel.
    /// Call after the panel moves.
    func placeImage() {
        guard let area, let window else { return }
        let rect = Screens.appKitRect(area)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = CGRect(x: rect.minX - window.frame.minX, y: rect.minY - window.frame.minY,
                                  width: rect.width, height: rect.height)
        CATransaction.commit()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onMouseDown?(event) }
    override func rightMouseDown(with event: NSEvent) { onMouseDown?(event) }
    override func otherMouseDown(with event: NSEvent) { onMouseDown?(event) }
    override func mouseDragged(with event: NSEvent) { onMouseDragged?(event) }
    override func mouseUp(with event: NSEvent) { onMouseUp?(event) }
    override func scrollWheel(with event: NSEvent) { onScroll?(event) }
}
