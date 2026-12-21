import SwiftUI

/// The play/pause button on the cover: a drop of water that behaves like one. Pausing lets it fall
/// onto the cover, squash, jiggle and settle, with ripples running outward. Resuming pulls it up
/// tall while a ripple gathers inward. The glass outline itself changes, so the cover stays bent
/// through the drop as it moves.
struct WaterDrop: View {
    var symbol: String
    var motion: DropMotion

    /// The settled drop's radius, and room around it for the wobble.
    static let radius: CGFloat = 14
    private static let room: CGFloat = 48

    var body: some View {
        // Runs only while the drop moves (about a second); still water costs nothing.
        TimelineView(.animation(paused: !motion.isMoving)) { context in
            let pose = motion.pose(at: context.date)
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 1.5, y: 0.5)
                .contentTransition(.symbolEffect(.replace))
                .offset(x: symbol == "play.fill" ? 1 : 0)
                // The symbol floats in the drop, so it moves with it, a little less.
                .scaleEffect(x: pose.scale * (1 + pose.wide * 0.7), y: pose.scale * (1 - pose.wide * 0.7))
                .frame(width: Self.room, height: Self.room)
                .background {
                    // Just the Waterdrop lens, no frost, so the cover (and its animation) shows
                    // through, bent at the edges.
                    ShapedGlass(shape: DropShape(radius: Self.radius * pose.scale, wide: pose.wide, lobes: pose.lobes),
                                frostInset: nil)
                        .environment(\.glassLook, GlassLook(style: .waterdrop, frost: 0))
                }
                .offset(y: pose.lift)
        }
        .frame(width: Self.radius * 2, height: Self.radius * 2)
    }
}

/// The rings a drop sends across the cover, under the drop.
struct DropRipples: View {
    var motion: DropMotion

    var body: some View {
        TimelineView(.animation(paused: !motion.isMoving)) { context in
            let rings = motion.isMoving ? motion.rings(at: context.date) : []
            Canvas { canvas, size in
                for ring in rings {
                    let rect = CGRect(x: size.width / 2 - ring.radius, y: size.height / 2 - ring.radius,
                                      width: ring.radius * 2, height: ring.radius * 2)
                    // A lit crest with a shaded trough just inside it reads as raised water.
                    canvas.stroke(Path(ellipseIn: rect.insetBy(dx: ring.width, dy: ring.width)),
                                  with: .color(.black.opacity(ring.opacity * 0.45)), lineWidth: ring.width)
                    canvas.stroke(Path(ellipseIn: rect), with: .color(.white.opacity(ring.opacity)), lineWidth: ring.width)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Where a moving drop is, worked out from the time since playback paused or resumed.
struct DropMotion: Equatable {
    enum Kind { case landing, lifting }

    var kind = Kind.landing
    var start = Date.distantPast
    var isMoving = false

    /// By then the wobble is too small to see.
    static let duration: TimeInterval = 1.1
    /// How long the drop falls before it touches the cover.
    private static let fall = 0.11

    struct Pose {
        var scale: CGFloat = 1
        /// Above 0 the drop is squashed wide, below 0 pulled up tall.
        var wide: CGFloat = 0
        /// A faster three-lobed wobble on top, which keeps it from looking mechanical.
        var lobes: CGFloat = 0
        var lift: CGFloat = 0
    }

    struct Ring {
        var radius: CGFloat
        var width: CGFloat
        var opacity: Double
    }

    func pose(at date: Date) -> Pose {
        guard isMoving else { return Pose() }
        let t = max(0, date.timeIntervalSince(start))
        switch kind {
        case .landing:
            // Big and high as it falls (closer to you), then surface tension takes over.
            let falling = 1 - Self.ease(t / Self.fall)
            let u = max(0, t - Self.fall)
            return Pose(scale: 1 + 0.3 * falling, wide: Self.wobble(u, size: 0.25, period: 0.33, fade: 0.2),
                        lobes: Self.wobble(u, size: 0.06, period: 0.19, fade: 0.15), lift: -7 * falling)
        case .lifting:
            return Pose(scale: 1 + Self.wobble(t, size: 0.14, period: 0.5, fade: 0.16),
                        wide: -Self.wobble(t, size: 0.27, period: 0.36, fade: 0.2),
                        lobes: Self.wobble(t, size: 0.05, period: 0.2, fade: 0.15),
                        lift: -Self.wobble(t, size: 4, period: 0.36, fade: 0.18))
        }
    }

    func rings(at date: Date) -> [Ring] {
        let t = date.timeIntervalSince(start)
        switch kind {
        case .landing:
            return [0.0, 0.13].enumerated().compactMap { index, delay in
                let p = (t - Self.fall - delay) / 0.62
                guard p > 0, p < 1 else { return nil }
                return Ring(radius: WaterDrop.radius + 25 * Self.ease(p), width: 0.5 + 1.6 * (1 - p),
                            opacity: (index == 0 ? 0.55 : 0.32) * pow(1 - p, 1.4))
            }
        case .lifting:
            let p = t / 0.34
            guard p > 0, p < 1 else { return [] }
            return [Ring(radius: WaterDrop.radius + 20 * (1 - Self.ease(p)), width: 0.5 + 1.2 * p, opacity: 0.42 * sin(.pi * p))]
        }
    }

    /// A damped swing that starts from rest, as a drop's surface does.
    private static func wobble(_ t: Double, size: Double, period: Double, fade: Double) -> CGFloat {
        CGFloat(size * exp(-t / fade) * sin(2 * .pi * t / period))
    }

    private static func ease(_ p: Double) -> Double {
        let p = min(1, max(0, p))
        return 1 - pow(1 - p, 3)
    }
}

/// A round drop, squashed or stretched, with a slight three-lobed wobble.
struct DropShape: Shape {
    var radius: CGFloat
    var wide: CGFloat = 0
    var lobes: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        guard wide != 0 || lobes != 0 else {
            return Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        var path = Path()
        let steps = 72
        for step in 0..<steps {
            let angle = Double(step) / Double(steps) * 2 * .pi
            let r = radius * (1 + wide * cos(2 * angle) + lobes * cos(3 * angle + .pi / 2))
            let point = CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}
