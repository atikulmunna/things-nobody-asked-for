import CoreGraphics
import Foundation

/// How the droid looks at one moment. Everything is 0...1 or -1...1, so poses blend smoothly.
struct DroidPose {
    enum Eyes { case open, happy, sorry }
    var eyes = Eyes.open
    /// 1 is wide open, 0 is shut (mid-blink).
    var eyelids: CGFloat = 1
    /// Where it looks: x to the right, y down.
    var look = CGPoint.zero
    /// 0 is closed, 1 is wide open.
    var lid: CGFloat = 0
    /// Positive squashes it flat, negative stretches it.
    var squash: CGFloat = 0
    /// Height above the ground, in units of its own height.
    var hop: CGFloat = 0
    /// 0 is hanging down, 1 is up in the air.
    var arms: CGFloat = 0
    /// Brightness of the antenna light.
    var glow: CGFloat = 0.3
    /// Brightness of the light shining from each eye, toward where it looks.
    var beam: CGFloat = 0
    /// How far the two lights lean apart, in radians.
    var beamSpread: CGFloat = 0.08
}

/// Draws the droid: a trash can with a face. Used by the app and by Scripts/make-icon.swift.
enum DroidArt {
    /// The droid lives in this box, y pointing down. The ground is at y = 110.
    static let box = CGSize(width: 100, height: 114)
    /// The opening files drop into.
    static let mouth = CGPoint(x: 50, y: 38)

    static func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    struct Palette {
        var bodyTop = color(0x5FF0B4), bodyBottom = color(0x0FA36C)
        var lidTop = color(0xB4FFDD), lidBottom = color(0x2BD493)
        var limb = color(0x0C8A5B), visor = color(0x04110B), eye = color(0xD4FF5C), inside = color(0x05402A)
        var wheel = color(0x35473F)
        /// On black a dark shadow can't be seen, so the droid stands in a pool of its own light.
        var ground = color(0x2EE59D, 0.2)

        static let green = Palette()
        static let yellow = Palette(bodyTop: color(0xFFE066), bodyBottom: color(0xDD9A00), lidTop: color(0xFFF4B8), lidBottom: color(0xFFC72E),
                                    limb: color(0xB57C00), visor: color(0x140E00), eye: color(0xFFF3A6), inside: color(0x4A3300),
                                    wheel: color(0x4D442E), ground: color(0xFFC72E, 0.2))
        static let blue = Palette(bodyTop: color(0x79CBFF), bodyBottom: color(0x1C6FE0), lidTop: color(0xC8E9FF), lidBottom: color(0x44A3FF),
                                  limb: color(0x1658B4), visor: color(0x030A15), eye: color(0x86F2FF), inside: color(0x062650),
                                  wheel: color(0x35465A), ground: color(0x44A3FF, 0.22))
        static let red = Palette(bodyTop: color(0xFF9A94), bodyBottom: color(0xD5303D), lidTop: color(0xFFCFCA), lidBottom: color(0xFF6B68),
                                 limb: color(0xA6222E), visor: color(0x150405), eye: color(0xFFDDB8), inside: color(0x4D0A10),
                                 wheel: color(0x4D3636), ground: color(0xFF5A5A, 0.2))
    }

    /// Draws into a y-down context, scaled to fit `rect`.
    static func draw(_ pose: DroidPose, in ctx: CGContext, rect: CGRect, palette: Palette = Palette()) {
        let scale = min(rect.width / box.width, rect.height / box.height)
        ctx.saveGState()
        ctx.translateBy(x: rect.midX - box.width * scale / 2, y: rect.midY - box.height * scale / 2)
        ctx.scaleBy(x: scale, y: scale)
        defer { ctx.restoreGState() }

        // Light on the ground, smaller while it's in the air.
        let spread = 1 - min(0.6, pose.hop * 2)
        ctx.setFillColor(palette.ground)
        ctx.fillEllipse(in: CGRect(x: 50 - 27 * spread, y: 107, width: 54 * spread, height: 6))

        ctx.translateBy(x: 50, y: 110 - pose.hop * box.height)
        ctx.scaleBy(x: 1 + pose.squash * 0.9, y: 1 - pose.squash)
        ctx.translateBy(x: -50, y: -110)

        // Wheels.
        ctx.setFillColor(palette.wheel)
        for x in [36.0, 64.0] { ctx.fillEllipse(in: CGRect(x: x - 6, y: 98, width: 12, height: 12)) }
        ctx.setFillColor(palette.lidBottom)
        for x in [36.0, 64.0] { ctx.fillEllipse(in: CGRect(x: x - 2, y: 102, width: 4, height: 4)) }

        // Arms swing up from the shoulders.
        ctx.setStrokeColor(palette.limb)
        ctx.setLineWidth(6)
        ctx.setLineCap(.round)
        for side in [-1.0, 1.0] {
            let angle = 0.32 + pose.arms * 2.1
            let shoulder = CGPoint(x: 50 + side * 26, y: 60)
            ctx.move(to: shoulder)
            ctx.addLine(to: CGPoint(x: shoulder.x + side * sin(angle) * 16, y: shoulder.y + cos(angle) * 16))
            ctx.strokePath()
        }

        // The dark inside, visible when the lid is up.
        ctx.setFillColor(palette.inside)
        ctx.fillEllipse(in: CGRect(x: 23, y: 34, width: 54, height: 10))

        // Body.
        let body = CGMutablePath()
        body.move(to: CGPoint(x: 21, y: 39))
        body.addLine(to: CGPoint(x: 79, y: 39))
        body.addArc(tangent1End: CGPoint(x: 73, y: 103), tangent2End: CGPoint(x: 50, y: 103), radius: 9)
        body.addArc(tangent1End: CGPoint(x: 27, y: 103), tangent2End: CGPoint(x: 21, y: 39), radius: 9)
        body.closeSubpath()
        fill(ctx, body, palette.bodyTop, palette.bodyBottom)
        ctx.setStrokeColor(color(0xFFFFFF, 0.16))
        ctx.setLineWidth(2.4)
        for (top, bottom) in [(39.0, 40.6), (50.0, 50.0), (61.0, 59.4)] {
            ctx.move(to: CGPoint(x: top, y: 84))
            ctx.addLine(to: CGPoint(x: bottom, y: 96))
            ctx.strokePath()
        }

        // Face.
        let visor = CGPath(roundedRect: CGRect(x: 29, y: 49, width: 42, height: 28), cornerWidth: 11, cornerHeight: 11, transform: nil)
        ctx.addPath(visor)
        ctx.setFillColor(palette.visor)
        ctx.fillPath()
        drawEyes(pose, ctx, palette)

        // Lid, hinged on the right, with the antenna on top.
        ctx.saveGState()
        ctx.translateBy(x: 80, y: 38)
        ctx.rotate(by: pose.lid * 0.95)
        ctx.translateBy(x: -80, y: -38)
        ctx.setStrokeColor(palette.limb)
        ctx.setLineWidth(2.6)
        ctx.move(to: CGPoint(x: 50, y: 28))
        ctx.addLine(to: CGPoint(x: 50, y: 13))
        ctx.strokePath()
        ctx.setFillColor(palette.eye.copy(alpha: 0.3 * pose.glow) ?? palette.eye)
        ctx.fillEllipse(in: CGRect(x: 41, y: 1, width: 18, height: 18))
        ctx.setFillColor(palette.eye.copy(alpha: 0.55 + 0.45 * pose.glow) ?? palette.eye)
        ctx.fillEllipse(in: CGRect(x: 46, y: 6, width: 8, height: 8))
        let dome = CGPath(roundedRect: CGRect(x: 39, y: 24, width: 22, height: 10), cornerWidth: 5, cornerHeight: 5, transform: nil)
        fill(ctx, dome, palette.lidTop, palette.lidBottom)
        let lid = CGPath(roundedRect: CGRect(x: 16, y: 29, width: 68, height: 11), cornerWidth: 5.5, cornerHeight: 5.5, transform: nil)
        fill(ctx, lid, palette.lidTop, palette.lidBottom)
        ctx.restoreGState()

        if pose.beam > 0 {
            drawBeams(pose, ctx, palette)
            // The eyes again, so they stay the brightest spot.
            drawEyes(pose, ctx, palette)
        }
    }

    /// How far the lights reach, in the droid's own units.
    static let beamLength: CGFloat = 175

    private static func eyeCenter(_ side: CGFloat, _ pose: DroidPose) -> CGPoint {
        CGPoint(x: 50 + side * 9 + pose.look.x * 4.5, y: 63 + pose.look.y * 4)
    }

    /// One cone per eye. Light adds up, so they're brightest where they overlap.
    private static func drawBeams(_ pose: DroidPose, _ ctx: CGContext, _ palette: Palette) {
        // A blink cuts the light off too.
        let strength = 0.66 * pose.beam * pose.eyelids
        let halfAngle = 0.27, eyeHalfWidth = 3.2
        let space = CGColorSpace(name: CGColorSpace.sRGB)
        // Fades with distance, and softly toward the sides.
        let turn = halfAngle / (2 * .pi)
        guard let fade = CGGradient(colorsSpace: space, colors: [1, 0.62, 0.27, 0].map { palette.eye.copy(alpha: strength * $0) ?? palette.eye } as CFArray,
                                    locations: [0, 0.3, 0.68, 1]),
              let sides = CGGradient(colorsSpace: space, colors: [0, 0, 0.8, 1, 0.8, 0, 0].map { color(0xFFFFFF, $0) } as CFArray,
                                     locations: [0, 0.5 - turn, 0.5 - turn * 0.6, 0.5, 0.5 + turn * 0.6, 0.5 + turn, 1]) else { return }
        for side in [-1.0, 1.0] {
            let eye = eyeCenter(side, pose)
            let lean = pose.look.x * 0.6 + side * pose.beamSpread
            let ahead = CGPoint(x: sin(lean), y: cos(lean)), across = CGPoint(x: cos(lean), y: -sin(lean))
            // The cone's tip lies behind the face, so the light is as wide as the eye where it leaves it.
            let tip = CGPoint(x: eye.x - ahead.x * eyeHalfWidth / tan(halfAngle), y: eye.y - ahead.y * eyeHalfWidth / tan(halfAngle))
            let end = CGPoint(x: eye.x + ahead.x * beamLength, y: eye.y + ahead.y * beamLength)
            let far = eyeHalfWidth + beamLength * tan(halfAngle)
            ctx.saveGState()
            ctx.move(to: CGPoint(x: eye.x - across.x * eyeHalfWidth, y: eye.y - across.y * eyeHalfWidth))
            ctx.addLine(to: CGPoint(x: eye.x + across.x * eyeHalfWidth, y: eye.y + across.y * eyeHalfWidth))
            ctx.addLine(to: CGPoint(x: end.x + across.x * far, y: end.y + across.y * far))
            ctx.addLine(to: CGPoint(x: end.x - across.x * far, y: end.y - across.y * far))
            ctx.closePath()
            ctx.clip()
            ctx.setBlendMode(.plusLighter)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setBlendMode(.normal)
            ctx.drawRadialGradient(fade, startCenter: eye, startRadius: 0, endCenter: eye, endRadius: beamLength, options: [])
            ctx.setBlendMode(.destinationIn)
            CGContextDrawConicGradient(ctx, sides, tip, atan2(ahead.y, ahead.x) - .pi)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
    }

    private static func drawEyes(_ pose: DroidPose, _ ctx: CGContext, _ palette: Palette) {
        ctx.setFillColor(palette.eye)
        ctx.setStrokeColor(palette.eye)
        ctx.setLineWidth(3)
        ctx.setLineCap(.round)
        for side in [-1.0, 1.0] {
            let center = eyeCenter(side, pose)
            switch pose.eyes {
            case .open:
                let height = max(1.6, 11 * pose.eyelids)
                let eye = CGRect(x: center.x - 3.4, y: center.y - height / 2, width: 6.8, height: height)
                ctx.addPath(CGPath(roundedRect: eye, cornerWidth: min(3.4, height / 2), cornerHeight: min(3.4, height / 2), transform: nil))
                ctx.fillPath()
            case .happy:
                ctx.move(to: CGPoint(x: center.x - 4.4, y: center.y + 2))
                ctx.addQuadCurve(to: CGPoint(x: center.x + 4.4, y: center.y + 2), control: CGPoint(x: center.x, y: center.y - 7))
                ctx.strokePath()
            case .sorry:
                ctx.move(to: CGPoint(x: center.x - 4, y: center.y + side * 1.6))
                ctx.addLine(to: CGPoint(x: center.x + 4, y: center.y - side * 1.6))
                ctx.strokePath()
            }
        }
    }

    private static func fill(_ ctx: CGContext, _ path: CGPath, _ top: CGColor, _ bottom: CGColor) {
        let bounds = path.boundingBox
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [top, bottom] as CFArray, locations: nil) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: bounds.minY), end: CGPoint(x: 0, y: bounds.maxY), options: [])
        }
        ctx.restoreGState()
    }
}
