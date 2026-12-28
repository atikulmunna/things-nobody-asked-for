import AppKit
import SwiftUI

/// Claude's coral, used for the agent character.
let agentCoral = Color(red: 0.87, green: 0.48, blue: 0.35)

/// A small pixel character that walks and blinks while the agent works.
struct AgentSprite: View {
    var working: Bool
    var color: Color = agentCoral
    var pixel: CGFloat = 1.6

    private static let body = [
        "..#######..",
        ".#########.",
        "##..###..##",
        "###########",
        ".#########.",
    ]
    private static let eyesClosed = "###########"
    private static let legs = [".##.....##.", "..##...##..", ".##.....##."]
    private static let legsResting = ".##.....##."

    var body: some View {
        AgentSpriteLayer(working: working, color: color, pixel: pixel)
            .frame(width: 11 * pixel, height: CGFloat(Self.body.count + 1) * pixel)
    }

    static let renderScale: CGFloat = 2
    /// Room around the pixels for the glow.
    private static let glowPad: CGFloat = 6
    @MainActor private static var poses: [String: CGImage] = [:]

    /// One pose, glow included, drawn once and reused.
    @MainActor
    static func pose(blink: Bool, frame: Int, working: Bool, color: Color, pixel: CGFloat) -> CGImage? {
        let rgba = NSColor(color).usingColorSpace(.sRGB).map {
            "\($0.redComponent),\($0.greenComponent),\($0.blueComponent),\($0.alphaComponent)"
        } ?? "?"
        let key = "\(blink)|\(frame)|\(working)|\(pixel)|\(rgba)"
        if let image = poses[key] { return image }
        let rows = body.enumerated().map { index, row in index == 2 && blink ? eyesClosed : row }
            + [working ? legs[frame] : legsResting]
        let drawing = Canvas { context, _ in
            for (y, row) in rows.enumerated() {
                for (x, cell) in row.enumerated() where cell == "#" {
                    let rect = CGRect(x: CGFloat(x) * pixel, y: CGFloat(y) * pixel, width: pixel, height: pixel)
                    context.fill(Path(rect.insetBy(dx: -0.05, dy: -0.05)), with: .color(color))
                }
            }
        }
        .frame(width: 11 * pixel, height: CGFloat(rows.count) * pixel)
        .shadow(color: color.opacity(working ? 0.55 : 0.25), radius: working ? 3 : 1.5)
        .padding(glowPad)
        let renderer = ImageRenderer(content: drawing)
        renderer.scale = renderScale
        guard let image = renderer.cgImage else { return nil }
        poses[key] = image
        return image
    }
}

/// The character as its own Core Animation layer, animated by a timer that swaps its picture.
/// Changing a SwiftUI view six times a second made SwiftUI lay out and commit the whole notch on
/// every frame (a few percent of CPU); swapping a layer's contents touches nothing else.
private struct AgentSpriteLayer: NSViewRepresentable {
    var working: Bool
    var color: Color
    var pixel: CGFloat

    func makeNSView(context: Context) -> AgentSpriteView { AgentSpriteView() }

    func updateNSView(_ view: AgentSpriteView, context: Context) {
        view.configure(working: working, color: color, pixel: pixel)
    }
}

final class AgentSpriteView: NSView {
    private let sprite = CALayer()
    private var working = false
    private var color = agentCoral
    private var pixel: CGFloat = 1.6
    /// The configuration the running animation was built for.
    private var built: String?

    /// One loop: 22 steps of 0.16 s, blinking on the first.
    private static let steps = 22
    private static let step: TimeInterval = 0.16

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        sprite.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(), "transform": NSNull()]
        sprite.contentsScale = AgentSprite.renderScale
        layer?.addSublayer(sprite)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(working: Bool, color: Color, pixel: CGFloat) {
        self.working = working
        self.color = color
        self.pixel = pixel
        build()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        built = nil
        build()
    }

    override func layout() {
        super.layout()
        built = nil
        build()
    }

    /// The walk and blink run as a Core Animation loop, played by the window server: macToys does
    /// nothing per frame (a timer swapping pictures, or SwiftUI redrawing, cost CPU all the time).
    private func build() {
        guard window != nil else { return }
        let key = "\(working)|\(pixel)|\(color)|\(bounds.size)"
        guard key != built else { return }
        let poses = (0..<Self.steps).compactMap { tick in
            AgentSprite.pose(blink: tick == 0, frame: working ? tick % 2 : 0, working: working, color: color, pixel: pixel)
        }
        guard poses.count == Self.steps, let first = poses.first else { return }
        built = key
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sprite.removeAllAnimations()
        sprite.contents = first
        sprite.bounds = CGRect(x: 0, y: 0, width: CGFloat(first.width) / AgentSprite.renderScale,
                               height: CGFloat(first.height) / AgentSprite.renderScale)
        sprite.position = CGPoint(x: bounds.midX, y: bounds.midY)

        let keyTimes = (0...Self.steps).map { NSNumber(value: Double($0) / Double(Self.steps)) }
        let contents = CAKeyframeAnimation(keyPath: "contents")
        contents.values = poses
        contents.keyTimes = keyTimes
        contents.calculationMode = .discrete
        var animations: [CAAnimation] = [contents]
        if working {
            // Every other step hops up a little.
            let hop = CAKeyframeAnimation(keyPath: "transform.translation.y")
            hop.values = (0..<Self.steps).map { $0 % 2 == 1 ? pixel * 0.6 : 0 }
            hop.keyTimes = keyTimes
            hop.calculationMode = .discrete
            animations.append(hop)
        }
        let loop = CAAnimationGroup()
        loop.animations = animations
        loop.duration = Double(Self.steps) * Self.step
        loop.repeatCount = .infinity
        loop.isRemovedOnCompletion = false
        sprite.add(loop, forKey: "walk")
        CATransaction.commit()
    }
}

/// A ring that spins in the color of what the agent is doing, with the phase icon inside.
struct PhaseRing: View {
    var phase: AgentPhase
    var size: CGFloat = 16

    var body: some View {
        ZStack {
            Circle().stroke(phase.color.opacity(0.22), lineWidth: 1.8)
            Image(systemName: phase.symbol)
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(phase.color)
        }
        .frame(width: size, height: size)
        .shadow(color: phase.color.opacity(0.45), radius: 2.5)
        .overlay(SpinningArc(color: phase.color, size: size))
    }
}

/// PhaseRing's comet-tailed arc, turning once every 1.4 s as a Core Animation loop. Spinning it in
/// SwiftUI redrew the whole notch 30 times a second while an agent worked.
struct SpinningArc: NSViewRepresentable {
    var color: Color
    var size: CGFloat

    func makeNSView(context: Context) -> SpinningArcView { SpinningArcView() }

    func updateNSView(_ view: SpinningArcView, context: Context) {
        view.configure(color: color, size: size)
    }
}

final class SpinningArcView: NSView {
    private let arc = CALayer()
    private var color = Color.white
    private var size: CGFloat = 16
    private var built: String?
    private static let pad: CGFloat = 5
    private static let scale: CGFloat = 2
    @MainActor private static var images: [String: CGImage] = [:]

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        arc.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(), "transform": NSNull()]
        arc.contentsScale = Self.scale
        layer?.addSublayer(arc)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(color: Color, size: CGFloat) {
        self.color = color
        self.size = size
        build()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        built = nil
        build()
    }

    override func layout() {
        super.layout()
        built = nil
        build()
    }

    private func build() {
        guard window != nil, let image = Self.image(color: color, size: size) else { return }
        let key = "\(color)|\(size)|\(bounds.size)"
        guard key != built else { return }
        built = key
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        arc.contents = image
        arc.bounds = CGRect(x: 0, y: 0, width: CGFloat(image.width) / Self.scale, height: CGFloat(image.height) / Self.scale)
        arc.position = CGPoint(x: bounds.midX, y: bounds.midY)
        if arc.animation(forKey: "spin") == nil {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            // Clockwise, head first (the layer's y axis points up).
            spin.toValue = -2 * Double.pi
            spin.duration = 1.4
            spin.repeatCount = .infinity
            spin.isRemovedOnCompletion = false
            arc.add(spin, forKey: "spin")
        }
        CATransaction.commit()
    }

    @MainActor
    private static func image(color: Color, size: CGFloat) -> CGImage? {
        let key = "\(color)|\(size)"
        if let image = images[key] { return image }
        let drawing = Circle()
            .trim(from: 0, to: 0.34)
            .stroke(AngularGradient(colors: [color.opacity(0.05), color], center: .center,
                                    startAngle: .degrees(0), endAngle: .degrees(122)),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .frame(width: size, height: size)
            .shadow(color: color.opacity(0.45), radius: 2.5)
            .padding(pad)
        let renderer = ImageRenderer(content: drawing)
        renderer.scale = scale
        guard let image = renderer.cgImage else { return nil }
        images[key] = image
        return image
    }
}

/// Played when a session finishes: a green ring that pops in and draws a checkmark.
struct DoneBadge: View {
    var size: CGFloat = 16

    @State private var drawn: CGFloat = 0
    @State private var scale: CGFloat = 0.5

    private let green = AgentPhase.done.color

    var body: some View {
        ZStack {
            Circle().fill(green.opacity(0.2))
            Circle().stroke(green, lineWidth: 1.8)
            CheckShape()
                .trim(from: 0, to: drawn)
                .stroke(green, style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round))
                .padding(size * 0.28)
        }
        .frame(width: size, height: size)
        .scaleEffect(scale)
        .shadow(color: green.opacity(0.6), radius: 3)
        .onAppear {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) { scale = 1 }
            withAnimation(.easeOut(duration: 0.35).delay(0.15)) { drawn = 1 }
        }
    }
}

struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.55))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.38, y: rect.maxY - rect.height * 0.08))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.1))
        return path
    }
}

/// "● Editing" capsule in the phase color.
struct PhaseBadge: View {
    var phase: AgentPhase

    var body: some View {
        Label(phase.title, systemImage: phase.symbol)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(phase.color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(phase.color.opacity(0.16)))
            .symbolEffect(.pulse, options: .repeating, isActive: phase.isWorking)
    }
}

/// One usage window: label, bar, percentage and reset time.
struct UsageBar: View {
    var label: String
    var fraction: Double?
    var resetText: String?

    private var tint: Color {
        guard let fraction else { return .gray }
        if fraction >= 0.85 { return Color(red: 1, green: 0.38, blue: 0.36) }
        if fraction >= 0.6 { return Color(red: 1, green: 0.68, blue: 0.3) }
        return Color(red: 0.42, green: 0.86, blue: 0.62)
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .fixedSize()
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.14))
                    Capsule()
                        .fill(tint.gradient)
                        .frame(width: max(4, geometry.size.width * (fraction ?? 0)))
                        .animation(.spring(response: 0.6, dampingFraction: 0.8), value: fraction)
                }
            }
            .frame(height: 5)
            Text(fraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "–")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .fixedSize()
            if let resetText {
                Text(resetText)
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .fixedSize()
            }
        }
    }
}

/// The Claude or OpenAI mark as a template image (white on clear, 64 px, in the app's Resources),
/// tinted like an SF Symbol by the surrounding foreground style.
struct AgentMark: View {
    let provider: AgentProvider

    @MainActor private static var images: [AgentProvider: NSImage] = [:]

    @MainActor private static func image(_ provider: AgentProvider) -> NSImage? {
        if let image = images[provider] { return image }
        guard let image = Bundle.main.image(forResource: provider == .claude ? "agent-claude" : "agent-codex") else { return nil }
        image.isTemplate = true
        images[provider] = image
        return image
    }

    var body: some View {
        if let image = Self.image(provider) {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: provider == .claude ? "sparkle" : "circle.hexagongrid")
                .resizable()
                .aspectRatio(contentMode: .fit)
        }
    }
}
