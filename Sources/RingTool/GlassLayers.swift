import AppKit

/// A Core Animation filter (private).
func filter(_ type: String) -> NSObject? {
    let sel = NSSelectorFromString("filterWithType:")
    guard let c = NSClassFromString("CAFilter") as? NSObject.Type, c.responds(to: sel), let f = c.perform(sel, with: type)?.takeUnretainedValue() as? NSObject else { return nil }
    f.setValue(type, forKey: "name"); return f
}
/// Maps every channel to `k * value + b`.
func setTone(_ filter: NSObject?, _ k: Float, _ b: Float) {
    var m: [Float] = [k, 0, 0, 0, b, 0, k, 0, 0, b, 0, 0, k, 0, b, 0, 0, 0, 1, 0]
    filter?.setValue(NSValue(bytes: &m, objCType: "{CAColorMatrix=ffffffffffffffffffff}"), forKey: "inputColorMatrix")
}

/// The layers that turn a `GlassRenderer.Frame` into glass. A backdrop layer (private, the same one
/// macOS uses for its own blurs) has the window server bend and blur what is behind the window. The
/// pixels never reach this app, so no Screen Recording permission is involved.
@MainActor
final class GlassLayers {
    let root = CALayer()
    private let size: CGSize
    private let backdrop: CALayer
    private let map = CALayer(), frost = CALayer(), mask = CALayer(), face = CALayer()
    private let blur: NSObject?, saturate: NSObject?, tone: NSObject?
    private static let maxOffset: CGFloat = 72

    init(size: CGSize, scale: CGFloat, zoom: CGFloat) {
        self.size = size
        backdrop = (NSClassFromString("CABackdropLayer") as? CALayer.Type)?.init() ?? CALayer()
        let lens = filter("displacementMap"); blur = filter("variableBlur"); tone = filter("colorMatrix"); saturate = filter("colorSaturate")
        lens?.setValue("map", forKey: "inputSourceSublayerName"); lens?.setValue(Self.maxOffset * 2 * zoom, forKey: "inputAmount")
        lens?.setValue(NSValue(point: NSPoint(x: 0.5, y: 0.5)), forKey: "inputOffset")
        blur?.setValue("frost", forKey: "inputSourceSublayerName"); blur?.setValue(true, forKey: "inputNormalizeEdges")
        map.name = "map"; frost.name = "frost"; map.contentsFormat = .RGBA16Float
        if NSStringFromClass(type(of: backdrop)) == "CABackdropLayer" {
            backdrop.setValue(true, forKey: "windowServerAware"); backdrop.setValue("GlassRing", forKey: "groupName"); backdrop.setValue(1.0, forKey: "scale")
        }
        backdrop.addSublayer(map); backdrop.addSublayer(frost); backdrop.mask = mask
        backdrop.filters = [lens, blur, saturate, tone].compactMap { $0 }
        face.contentsScale = scale; mask.contentsScale = scale
        root.addSublayer(backdrop); root.addSublayer(face)
        root.frame = CGRect(origin: .zero, size: size); face.frame = root.bounds
        focus(on: root.bounds)
    }

    func setLook(_ style: GlassStyle, frost amount: Double, dark: Bool) {
        let (k, b) = style.tone(frost: amount, dark: dark); setTone(tone, k, b)
        saturate?.setValue(style.saturation(dark: dark), forKey: "inputAmount")
        blur?.setValue(style.blur(frost: amount), forKey: "inputRadius")
        backdrop.filters = backdrop.filters // filters are copied when assigned
    }

    /// Limits the live backdrop to `rect`, so the resting handle costs next to nothing.
    func focus(on rect: CGRect) {
        guard backdrop.frame != rect else { return }
        backdrop.frame = rect
        let unit = CGRect(x: rect.minX / size.width, y: rect.minY / size.height, width: rect.width / size.width, height: rect.height / size.height)
        for l in [map, frost, mask] { l.frame = backdrop.bounds; l.contentsRect = unit }
    }

    /// Fades the glass itself; used to keep the resting handle discreet.
    func setOpacity(_ value: Float) { backdrop.opacity = value; face.opacity = value }

    func show(_ f: GlassRenderer.Frame) {
        map.contents = f.map.surface; frost.contents = f.frost.surface; mask.contents = f.mask.surface; face.contents = f.face.surface
    }
}
