// Draws macToys' icons and writes Resources/AppIcon.icns and Resources/tool-*.icns.
// Run from the project root:  swift Scripts/make-icons.swift [preview folder]
//
// The macToys logo is cut from Resources/macToys-logo.png (glass layers with a lightning bolt, on a
// black background with a glow). The tools are Apple-style gradient squircles (sky blue, music red,
// bridge gold, meadow green, bay teal) with white glass glyphs, whose shadows are tinted with the icon's own colour.
import AppKit
import SwiftUI

let canvas: CGFloat = 1024
/// Apple's macOS icon grid: an 824 pt squircle in a 1024 canvas.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyRadius: CGFloat = 186

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}
func white(_ alpha: CGFloat) -> CGColor { CGColor(gray: 1, alpha: alpha) }

/// Rounded rectangle with Apple's continuous ("squircle") corners.
func squircle(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
}

func capsule(_ rect: CGRect) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: min(rect.width, rect.height) / 2, cornerHeight: min(rect.width, rect.height) / 2, transform: nil)
}

/// Fills `path` with a linear gradient from `start` to `end`.
func gradientFill(_ ctx: CGContext, _ path: CGPath, _ colors: [CGColor], from start: CGPoint, to end: CGPoint) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)!
    ctx.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}

/// White glass: a soft shadow in the icon's tint, then white fading slightly toward the bottom.
func glass(_ ctx: CGContext, _ path: CGPath, shadow: CGColor, alpha: CGFloat = 1) {
    let box = path.boundingBox
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: shadow)
    ctx.addPath(path)
    ctx.setFillColor(white(alpha))
    ctx.fillPath()
    ctx.restoreGState()
    gradientFill(ctx, path, [white(alpha), white(alpha * 0.86)], from: CGPoint(x: box.midX, y: box.minY), to: CGPoint(x: box.midX, y: box.maxY))
}

/// The gradient squircle with a glassy rim light and a soft sheen at the top.
func background(_ ctx: CGContext, _ stops: [CGColor]) {
    let shape = squircle(body, bodyRadius)
    gradientFill(ctx, shape, stops, from: CGPoint(x: body.minX + 140, y: body.minY), to: CGPoint(x: body.maxX - 140, y: body.maxY))
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    // Sheen: light falling on the top of the glass.
    let sheen = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [white(0.22), white(0)] as CFArray, locations: nil)!
    ctx.drawRadialGradient(sheen, startCenter: CGPoint(x: 380, y: 130), startRadius: 0,
                           endCenter: CGPoint(x: 380, y: 130), endRadius: 620, options: [])
    ctx.restoreGState()
    // Rim: a thin light edge, brightest at the top.
    ctx.saveGState()
    ctx.addPath(squircle(body.insetBy(dx: 2, dy: 2), bodyRadius - 2))
    ctx.setLineWidth(4)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let rim = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [white(0.55), white(0.08), white(0.2)] as CFArray, locations: [0, 0.6, 1])!
    ctx.drawLinearGradient(rim, start: CGPoint(x: 512, y: body.minY), end: CGPoint(x: 512, y: body.maxY), options: [])
    ctx.restoreGState()
}

/// Notch outline hanging from `top`, with concave flares where it meets the edge (y grows down).
func notchPath(centerX: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat, flare: CGFloat, bottom: CGFloat) -> CGPath {
    let minX = centerX - width / 2, maxX = centerX + width / 2
    let k: CGFloat = 0.58
    let p = CGMutablePath()
    p.move(to: CGPoint(x: minX, y: top))
    p.addCurve(to: CGPoint(x: minX + flare, y: top + flare),
               control1: CGPoint(x: minX + flare * k, y: top), control2: CGPoint(x: minX + flare, y: top + flare * (1 - k)))
    p.addLine(to: CGPoint(x: minX + flare, y: top + height - bottom))
    p.addCurve(to: CGPoint(x: minX + flare + bottom, y: top + height),
               control1: CGPoint(x: minX + flare, y: top + height - bottom * (1 - k)),
               control2: CGPoint(x: minX + flare + bottom * (1 - k), y: top + height))
    p.addLine(to: CGPoint(x: maxX - flare - bottom, y: top + height))
    p.addCurve(to: CGPoint(x: maxX - flare, y: top + height - bottom),
               control1: CGPoint(x: maxX - flare - bottom * (1 - k), y: top + height),
               control2: CGPoint(x: maxX - flare, y: top + height - bottom * (1 - k)))
    p.addLine(to: CGPoint(x: maxX - flare, y: top + flare))
    p.addCurve(to: CGPoint(x: maxX, y: top),
               control1: CGPoint(x: maxX - flare, y: top + flare * (1 - k)), control2: CGPoint(x: maxX - flare * k, y: top))
    p.closeSubpath()
    return p
}

// MARK: Palettes

struct Palette {
    let stops: [CGColor]
    /// For shadows and glyph ink: a deeper shade of the same hue.
    let deep: UInt32
    let ink: [CGColor]
}

let sky = Palette(stops: [color(0x62C6FA), color(0x3B82F2), color(0x2F55CF)], deep: 0x1D3A9E,
                  ink: [color(0x3E8BF5), color(0x2D5BD4)])
let music = Palette(stops: [color(0xFF8A6B), color(0xF4475C), color(0xC9214B)], deep: 0x86122F,
                    ink: [color(0xFF6A5C), color(0xD62A4C)])
let bridge = Palette(stops: [color(0xFFD35C), color(0xFFAC3E), color(0xF57A27)], deep: 0xA94F14,
                     ink: [color(0xFFA63D), color(0xF0782C)])
let bay = Palette(stops: [color(0x4FDCC6), color(0x23A9CB), color(0x2366D6)], deep: 0x15468F,
                  ink: [color(0x1FBFB4), color(0x2378D6)])
let meadow = Palette(stops: [color(0xA6EB6A), color(0x3FCB6B), color(0x13995E)], deep: 0x0A6140,
                     ink: [color(0x3CC86A), color(0x14965C)])
func shadow(_ palette: Palette, _ alpha: CGFloat = 0.42) -> CGColor { color(palette.deep, alpha) }

// MARK: Glyphs

func drawClipboard(_ ctx: CGContext, in rect: CGRect, palette: Palette, scale s: CGFloat = 1, withShadow: Bool = true) {
    // A card from the history peeking out behind.
    let back = CGRect(x: rect.minX + 66 * s, y: rect.minY - 46 * s, width: rect.width - 132 * s, height: 140 * s)
    ctx.addPath(squircle(back, 56 * s))
    ctx.setFillColor(white(0.42))
    ctx.fillPath()
    glass(ctx, squircle(rect, 80 * s), shadow: withShadow ? shadow(palette) : white(0))
    // The clip.
    let clip = CGRect(x: rect.midX - 100 * s, y: rect.minY - 40 * s, width: 200 * s, height: 86 * s)
    gradientFill(ctx, capsule(clip), palette.ink, from: CGPoint(x: clip.minX, y: clip.minY), to: CGPoint(x: clip.maxX, y: clip.maxY))
    ctx.addPath(capsule(clip.insetBy(dx: 52 * s, dy: 28 * s)))
    ctx.setFillColor(white(0.95))
    ctx.fillPath()
    // Lines of copied text.
    for (row, width) in [CGFloat(0.66), 0.54, 0.38].enumerated() {
        let line = CGRect(x: rect.minX + 84 * s, y: rect.minY + 150 * s + CGFloat(row) * 84 * s,
                          width: (rect.width - 168 * s) * width / 0.66, height: 42 * s)
        gradientFill(ctx, capsule(line), palette.ink.map { $0.copy(alpha: 0.9)! },
                     from: CGPoint(x: line.minX, y: line.midY), to: CGPoint(x: line.maxX, y: line.midY))
    }
}

func drawClipboardIcon(_ ctx: CGContext) {
    background(ctx, sky.stops)
    drawClipboard(ctx, in: CGRect(x: 272, y: 300, width: 480, height: 520), palette: sky)
}

func drawNotchIcon(_ ctx: CGContext) {
    background(ctx, music.stops)
    // The notch, open: a white panel hanging from the top edge, playing music.
    let panel = notchPath(centerX: 512, top: body.minY, width: 588, height: 352, flare: 40, bottom: 100)
    ctx.saveGState()
    ctx.addPath(squircle(body, bodyRadius))
    ctx.clip()
    glass(ctx, panel, shadow: shadow(music, 0.45))
    ctx.restoreGState()
    let art = CGRect(x: 298, y: 192, width: 160, height: 160)
    gradientFill(ctx, squircle(art, 40), [color(0xFFB04A), color(0xF0567A)], from: CGPoint(x: art.minX, y: art.minY), to: CGPoint(x: art.maxX, y: art.maxY))
    let title = CGRect(x: 488, y: 216, width: 238, height: 38)
    gradientFill(ctx, capsule(title), music.ink, from: CGPoint(x: title.minX, y: 0), to: CGPoint(x: title.maxX, y: 0))
    ctx.addPath(capsule(CGRect(x: 488, y: 286, width: 160, height: 30)))
    ctx.setFillColor(color(music.deep, 0.28))
    ctx.fillPath()
    let track = CGRect(x: 298, y: 390, width: 428, height: 18)
    ctx.addPath(capsule(track))
    ctx.setFillColor(color(music.deep, 0.16))
    ctx.fillPath()
    let played = CGRect(x: track.minX, y: track.minY, width: track.width * 0.62, height: track.height)
    gradientFill(ctx, capsule(played), music.ink, from: CGPoint(x: played.minX, y: 0), to: CGPoint(x: played.maxX, y: 0))
    // The sound wave the seek bar turns into while music plays.
    let wave = CGMutablePath()
    for step in 0...120 {
        let t = CGFloat(step) / 120
        let x = 236 + t * 552
        let envelope = sin(t * .pi)
        let y = 676 + sin(t * .pi * 5) * 74 * envelope
        step == 0 ? wave.move(to: CGPoint(x: x, y: y)) : wave.addLine(to: CGPoint(x: x, y: y))
    }
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 26, color: shadow(music, 0.4))
    ctx.addPath(wave)
    ctx.setStrokeColor(white(0.96))
    ctx.setLineWidth(34)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()
}

func drawWindow(_ ctx: CGContext, _ rect: CGRect, radius: CGFloat, palette: Palette, dots: CGFloat, lines: Bool) {
    glass(ctx, squircle(rect, radius), shadow: shadow(palette))
    for (index, hex) in [UInt32(0xFF5F57), 0xFEBC2E, 0x28C840].enumerated() {
        ctx.addEllipse(in: CGRect(x: rect.minX + dots * 1.6 + CGFloat(index) * dots * 1.55, y: rect.minY + dots * 1.5, width: dots, height: dots))
        ctx.setFillColor(color(hex))
        ctx.fillPath()
    }
    guard lines else { return }
    for (row, width) in [CGFloat(0.62), 0.48, 0.34].enumerated() {
        let line = CGRect(x: rect.minX + rect.width * 0.12, y: rect.minY + rect.height * (0.4 + CGFloat(row) * 0.17),
                          width: rect.width * width, height: rect.height * 0.085)
        gradientFill(ctx, capsule(line), palette.ink.map { $0.copy(alpha: 0.85)! },
                     from: CGPoint(x: line.minX, y: 0), to: CGPoint(x: line.maxX, y: 0))
    }
}

func drawPinIcon(_ ctx: CGContext) {
    background(ctx, bridge.stops)
    // A window behind, in glass.
    let back = CGRect(x: 196, y: 286, width: 420, height: 320)
    ctx.addPath(squircle(back, 60))
    ctx.setFillColor(white(0.36))
    ctx.fillPath()
    // The pinned window in its blue border: sky against the bridge.
    let front = CGRect(x: 336, y: 410, width: 470, height: 356)
    let ring = squircle(front.insetBy(dx: -28, dy: -28), 86)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: shadow(bridge, 0.45))
    ctx.addPath(ring)
    ctx.setFillColor(color(0x2F6BEA))
    ctx.fillPath()
    ctx.restoreGState()
    gradientFill(ctx, ring, [color(0x5AA2FF), color(0x2C5FE0)], from: CGPoint(x: 0, y: front.minY - 28), to: CGPoint(x: 0, y: front.maxY + 28))
    drawWindow(ctx, front, radius: 58, palette: bridge, dots: 26, lines: true)
    // A push pin in the corner, leaning in.
    ctx.saveGState()
    ctx.translateBy(x: 704, y: 430)
    ctx.rotate(by: 0.62)
    ctx.scaleBy(x: 0.82, y: 0.82)
    ctx.setShadow(offset: CGSize(width: -6, height: -12), blur: 24, color: shadow(bridge, 0.5))
    let pin = CGMutablePath()
    pin.addPath(capsule(CGRect(x: -80, y: -236, width: 160, height: 52)))
    pin.addRect(CGRect(x: -46, y: -194, width: 92, height: 104))
    pin.addPath(capsule(CGRect(x: -114, y: -104, width: 228, height: 46)))
    ctx.addPath(pin)
    ctx.setFillColor(white(0.98))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.translateBy(x: 704, y: 430)
    ctx.rotate(by: 0.62)
    ctx.scaleBy(x: 0.82, y: 0.82)
    let needle = CGMutablePath()
    needle.move(to: CGPoint(x: -12, y: -60))
    needle.addLine(to: CGPoint(x: 12, y: -60))
    needle.addLine(to: CGPoint(x: 0, y: 70))
    needle.closeSubpath()
    ctx.addPath(needle)
    ctx.setFillColor(white(0.85))
    ctx.fillPath()
    ctx.restoreGState()
}

func drawTerminalIcon(_ ctx: CGContext) {
    background(ctx, bay.stops)
    // Xcode's window, with the terminal docked along its bottom.
    let window = CGRect(x: 196, y: 248, width: 632, height: 528)
    drawWindow(ctx, window, radius: 76, palette: bay, dots: 30, lines: false)
    for (row, width) in [CGFloat(250), 330, 200].enumerated() {
        let line = CGRect(x: window.minX + 70 + (row == 1 ? 40 : 0), y: window.minY + 118 + CGFloat(row) * 56, width: width, height: 30)
        ctx.addPath(capsule(line))
        ctx.setFillColor(color(bay.deep, 0.22))
        ctx.fillPath()
    }
    let panel = CGRect(x: window.minX + 30, y: window.minY + 300, width: window.width - 60, height: window.height - 330)
    gradientFill(ctx, squircle(panel, 50), [color(0x1B2A4A), color(0x111A33)], from: CGPoint(x: 0, y: panel.minY), to: CGPoint(x: 0, y: panel.maxY))
    let prompt = CGMutablePath()
    prompt.move(to: CGPoint(x: panel.minX + 70, y: panel.minY + 52))
    prompt.addLine(to: CGPoint(x: panel.minX + 134, y: panel.midY))
    prompt.addLine(to: CGPoint(x: panel.minX + 70, y: panel.maxY - 52))
    ctx.addPath(prompt)
    ctx.setStrokeColor(color(0x5CF2CF))
    ctx.setLineWidth(30)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.addPath(capsule(CGRect(x: panel.minX + 168, y: panel.maxY - 80, width: 96, height: 30)))
    ctx.setFillColor(color(0x5CF2CF))
    ctx.fillPath()
}

func drawRingIcon(_ ctx: CGContext) {
    background(ctx, meadow.stops)
    // The ring, opened from the right edge of the screen: a band of white glass, running off the
    // top and bottom, around a frosted hub.
    let hub = CGPoint(x: body.maxX, y: 512)
    let band = CGMutablePath()
    band.addArc(center: hub, radius: 560, startAngle: .pi / 2, endAngle: 3 * .pi / 2, clockwise: false)
    band.addArc(center: hub, radius: 330, startAngle: 3 * .pi / 2, endAngle: .pi / 2, clockwise: true)
    band.closeSubpath()
    ctx.saveGState()
    ctx.addPath(squircle(body, bodyRadius))
    ctx.clip()
    ctx.addPath(CGPath(ellipseIn: CGRect(x: hub.x - 250, y: hub.y - 250, width: 500, height: 500), transform: nil))
    ctx.setFillColor(white(0.34))
    ctx.fillPath()
    glass(ctx, band, shadow: shadow(meadow, 0.45))
    ctx.restoreGState()
    // Quick actions on the hub.
    for angle in [CGFloat(-40), 0, 40] {
        let a = angle * .pi / 180, center = CGPoint(x: hub.x - cos(a) * 160, y: hub.y + sin(a) * 160)
        ctx.addEllipse(in: CGRect(x: center.x - 27, y: center.y - 27, width: 54, height: 54))
        ctx.setFillColor(white(0.96))
        ctx.fillPath()
    }
    // Pinned apps along the band; the one under the pointer swells, like the Dock.
    let apps: [(angle: CGFloat, size: CGFloat, colors: [CGColor])] = [
        (-50, 100, [color(0x62C6FA), color(0x2F55CF)]),
        (-25, 116, [color(0xFFD35C), color(0xF57A27)]),
        (0, 156, [color(0xFF8A6B), color(0xC9214B)]),
        (25, 116, [color(0x4FDCC6), color(0x2366D6)]),
        (50, 100, [color(0x9AA6B8), color(0x4B5568)]),
    ]
    for app in apps {
        let a = app.angle * .pi / 180, center = CGPoint(x: hub.x - cos(a) * 445, y: hub.y + sin(a) * 445)
        let tile = squircle(CGRect(x: center.x - app.size / 2, y: center.y - app.size / 2, width: app.size, height: app.size), app.size * 0.24)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 22, color: color(0x0A3D2A, 0.32))
        ctx.addPath(tile)
        ctx.setFillColor(app.colors[1])
        ctx.fillPath()
        ctx.restoreGState()
        gradientFill(ctx, tile, app.colors, from: CGPoint(x: center.x, y: center.y - app.size / 2), to: CGPoint(x: center.x, y: center.y + app.size / 2))
    }
}

/// The logo's rounded square in Resources/macToys-logo.png spans x 332–1184, y 86–948 (pixels from the
/// top left), on a black background with a glow. Its corners are rounder than Apple's (about 30% of
/// the width, against 22.5%), and macOS sets any icon that isn't exactly Apple's shape on a dark plate.
/// So the artwork is enlarged by `logoZoom` about its centre, until its corners cover Apple's, and
/// masked with Apple's shape. That trims a sliver of the edge, rim included.
let logoZoom: CGFloat = 1.08
let logoCrop: CGRect = {
    let center = CGPoint(x: 758, y: 517)
    let size = CGSize(width: 852 / logoZoom, height: 862 / logoZoom)
    return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height).integral
}()

func renderLogo(size: Int) -> Data {
    guard let source = NSImage(contentsOfFile: "Resources/macToys-logo.png")?.cgImage(forProposedRect: nil, context: nil, hints: nil),
          let cropped = source.cropping(to: logoCrop) else { fatalError("Resources/macToys-logo.png is missing") }
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(size) / canvas, y: CGFloat(size) / canvas)
    ctx.interpolationQuality = .high
    ctx.addPath(squircle(body, bodyRadius))
    ctx.clip()
    ctx.draw(cropped, in: body)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

// MARK: Output

func render(_ draw: (CGContext) -> Void, size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(size) / canvas, y: CGFloat(size) / canvas)
    // Work top-down.
    ctx.translateBy(x: 0, y: canvas)
    ctx.scaleBy(x: 1, y: -1)
    draw(ctx)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let icons: [(file: String, draw: ((CGContext) -> Void)?)] = [
    ("AppIcon", nil),
    ("tool-clipboard", drawClipboardIcon),
    ("tool-notch", drawNotchIcon),
    ("tool-pin", drawPinIcon),
    ("tool-ring", drawRingIcon),
    ("tool-terminal", drawTerminalIcon),
]
let previews = CommandLine.arguments.count > 1 ? URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true) : nil
let fm = FileManager.default
for icon in icons {
    let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(icon.file).iconset")
    try? fm.removeItem(at: iconset)
    try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        try (icon.draw.map { render($0, size: base) } ?? renderLogo(size: base)).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
        try (icon.draw.map { render($0, size: base * 2) } ?? renderLogo(size: base * 2)).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
    }
    let iconutil = Process()
    iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    iconutil.arguments = ["-c", "icns", iconset.path, "-o", "Resources/\(icon.file).icns"]
    try iconutil.run()
    iconutil.waitUntilExit()
    if let previews {
        try fm.createDirectory(at: previews, withIntermediateDirectories: true)
        try (icon.draw.map { render($0, size: 512) } ?? renderLogo(size: 512)).write(to: previews.appendingPathComponent("\(icon.file).png"))
    }
    print(iconutil.terminationStatus == 0 ? "Wrote Resources/\(icon.file).icns" : "iconutil failed for \(icon.file)")
}
