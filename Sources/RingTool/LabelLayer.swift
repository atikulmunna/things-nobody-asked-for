import AppKit

/// The name next to the ring, like the Dock's: dark glass, a hairline edge and a tail that touches
/// the ring beside the icon it names. Its frame is the body; the tail sticks out on the right.
@MainActor
final class LabelLayer: CALayer {
    private let glass: CALayer, shape = CAShapeLayer(), edge = CAShapeLayer(), text = CATextLayer()
    private let blur = filter("gaussianBlur"), tone = filter("colorMatrix"), hasGlass: Bool
    static let tail: CGFloat = 8

    init(scale: CGFloat) {
        let backdrop = (NSClassFromString("CABackdropLayer") as? CALayer.Type)?.init(); glass = backdrop ?? CALayer(); hasGlass = backdrop != nil && blur != nil && tone != nil
        super.init()
        if hasGlass { glass.setValue(true, forKey: "windowServerAware"); glass.setValue("GlassRingLabel", forKey: "groupName"); glass.setValue(1.0, forKey: "scale"); blur?.setValue(9, forKey: "inputRadius"); blur?.setValue(true, forKey: "inputNormalizeEdges") }
        glass.mask = shape; edge.fillColor = nil; edge.lineWidth = 0.5
        for l in [shape, edge] { l.contentsScale = scale }; text.contentsScale = scale; text.truncationMode = .middle
        shadowOpacity = 0.22; shadowRadius = 6; shadowOffset = CGSize(width: 0, height: -2); opacity = 0
        addSublayer(glass); addSublayer(edge); addSublayer(text); setDark(true)
    }
    override init(layer: Any) { glass = CALayer(); hasGlass = false; super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func setDark(_ dark: Bool) {
        setTone(tone, dark ? 0.2 : 0.24, dark ? 0.12 : 0.72)
        if hasGlass { glass.filters = [blur, tone].compactMap { $0 } } else { glass.backgroundColor = NSColor(white: dark ? 0.17 : 0.93, alpha: 0.95).cgColor }
        edge.strokeColor = NSColor(white: dark ? 1 : 0, alpha: dark ? 0.3 : 0.14).cgColor
    }

    /// Lays the label out with the end nearest the ring (the tip of the tail, if any) at `anchor`.
    func show(_ string: NSAttributedString, at anchor: CGPoint, tail: Bool, onLeft: Bool) {
        if (text.string as? NSAttributedString) != string { text.string = string }
        let size = string.size(), w = min(236, ceil(size.width) + 2 + 26), h = ceil(size.height) + 10, t = tail ? Self.tail : 0
        frame = CGRect(x: onLeft ? anchor.x + t : anchor.x - w - t, y: anchor.y - h / 2, width: w, height: h)
        text.frame = CGRect(x: 13, y: 5, width: w - 26, height: ceil(size.height))
        glass.frame = CGRect(x: onLeft ? -t - 2 : 0, y: 0, width: w + t + 2, height: h)
        var flip = CGAffineTransform(translationX: w, y: 0).scaledBy(x: -1, y: 1), shift = CGAffineTransform(translationX: onLeft ? t + 2 : 0, y: 0)
        let right = Self.outline(w, h, tail: tail), path = onLeft ? right.copy(using: &flip) ?? right : right
        shape.path = path.copy(using: &shift); edge.path = path; shadowPath = path
    }

    private static func outline(_ w: CGFloat, _ h: CGFloat, tail: Bool) -> CGPath {
        guard tail else { return CGPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h), cornerWidth: h / 2, cornerHeight: h / 2, transform: nil) }
        let r = h / 2, c = CGPoint(x: w - r, y: r), a = CGFloat.pi * 0.23, tip = w + Self.tail, p = CGMutablePath()
        let x = c.x + r * cos(a), dy = r * sin(a), tx = sin(a) * 5, ty = cos(a) * 5
        p.move(to: CGPoint(x: r, y: h)); p.addArc(center: CGPoint(x: r, y: r), radius: r, startAngle: .pi / 2, endAngle: .pi * 1.5, clockwise: false)
        p.addArc(center: c, radius: r, startAngle: -.pi / 2, endAngle: -a, clockwise: false)
        p.addCurve(to: CGPoint(x: tip - 0.8, y: r - 1.3), control1: CGPoint(x: x + tx, y: r - dy + ty), control2: CGPoint(x: tip - 3, y: r - 2.4))
        p.addQuadCurve(to: CGPoint(x: tip - 0.8, y: r + 1.3), control: CGPoint(x: tip + 0.6, y: r))
        p.addCurve(to: CGPoint(x: x, y: r + dy), control1: CGPoint(x: tip - 3, y: r + 2.4), control2: CGPoint(x: x + tx, y: r + dy - ty))
        p.addArc(center: c, radius: r, startAngle: a, endAngle: .pi / 2, clockwise: false); p.closeSubpath(); return p
    }
}
