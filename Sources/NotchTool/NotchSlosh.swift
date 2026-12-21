import SwiftUI

/// How far the hanging water is out of shape at one moment, in points.
struct SloshPose: Equatable {
    /// Above 0 the bottom sags in the middle, below 0 it draws up.
    var belly: CGFloat = 0
    /// The lower part leans to this side.
    var sway: CGFloat = 0
    /// Water piled up on one side of the bottom edge.
    var tilt: CGFloat = 0

    static let still = SloshPose()
    /// The most the outline ever leaves its frame (the glass views need that much room).
    static let reach: CGFloat = 22

    /// Moves a point of the notch's outline. The top stays fixed to the screen's edge; the further
    /// down, the freer the water.
    func moved(_ p: CGPoint, in rect: CGRect) -> CGPoint {
        guard self != .still, rect.width > 0, rect.height > 0 else { return p }
        let depth = min(1, max(0, (p.y - rect.minY) / rect.height))
        let across = min(1, max(0, (p.x - rect.minX) / rect.width))
        let side = across * 2 - 1
        let middle = pow(sin(.pi * across), 2)
        // What sags in the middle is drawn from the sides, so the amount of water stays the same.
        let pinch = -belly * 0.32 * side * abs(side) * sin(.pi * min(1, depth * 0.92))
        let x = p.x + sway * depth * depth + pinch
        let y = p.y + pow(depth, 3) * (belly * middle + tilt * middle * -cos(.pi * across) * 1.5)
        return CGPoint(x: x, y: y)
    }

    func moved(_ path: Path, in rect: CGRect) -> Path {
        guard self != .still else { return path }
        var result = Path()
        path.forEach { element in
            switch element {
            case .move(let to): result.move(to: moved(to, in: rect))
            case .line(let to): result.addLine(to: moved(to, in: rect))
            case .quadCurve(let to, let c): result.addQuadCurve(to: moved(to, in: rect), control: moved(c, in: rect))
            case .curve(let to, let c1, let c2):
                result.addCurve(to: moved(to, in: rect), control1: moved(c1, in: rect), control2: moved(c2, in: rect))
            case .closeSubpath: result.closeSubpath()
            }
        }
        return result
    }
}

/// The notch's water: every touch adds a damped swing, and the swings add up, so a second touch
/// carries on from the first instead of restarting it.
struct NotchSlosh: Equatable {
    enum Touch: Equatable {
        /// The water drops out of the notch and hangs, or is drawn back up.
        case open, close
        /// Another page: the notch grows or shrinks.
        case page
        /// The next player came in; fingers moved this way (-1 left, 1 right).
        case push(CGFloat)
        /// Let go while leaning by this much.
        case release(CGFloat)
        /// The pause drop landed on the cover, or lifted off.
        case dropLanded, dropLifted
    }

    private struct Swing: Equatable {
        var touch: Touch
        var start: Date
    }

    private var swings: [Swing] = []
    /// The lean while fingers hold it.
    var held: CGFloat = 0
    var isMoving: Bool { !swings.isEmpty }

    /// By then a swing has faded to a fraction of a point.
    static let duration: TimeInterval = 1.7

    mutating func add(_ touch: Touch, at date: Date) {
        swings.append(Swing(touch: touch, start: date))
        if swings.count > 6 { swings.removeFirst() }
    }

    mutating func settle(at date: Date) {
        swings.removeAll { date.timeIntervalSince($0.start) >= Self.duration }
    }

    func pose(at date: Date) -> SloshPose {
        var pose = SloshPose(sway: held, tilt: held * 0.35)
        for swing in swings {
            let t = date.timeIntervalSince(swing.start)
            guard t > 0 else { continue }
            switch swing.touch {
            case .open:
                // It sags as its weight arrives, a moment after it starts to fall.
                pose.belly += Self.swing(t - 0.10, 25, period: 0.52, fade: 0.30)
            case .close:
                pose.belly -= Self.swing(t, 12, period: 0.5, fade: 0.2)
            case .page:
                pose.belly += Self.swing(t - 0.04, 13, period: 0.48, fade: 0.26)
            case .push(let side):
                pose.sway += side * Self.swing(t, 20, period: 0.58, fade: 0.34)
                // The surface follows the body a quarter swing later.
                pose.tilt += side * Self.swing(t - 0.09, 11, period: 0.58, fade: 0.34)
                pose.belly += Self.swing(t, 6, period: 0.42, fade: 0.28)
            case .release(let lean):
                pose.sway += lean * Self.letGo(t, period: 0.55, fade: 0.28)
                pose.tilt += lean * 0.35 * Self.letGo(t, period: 0.55, fade: 0.28)
            case .dropLanded:
                pose.belly += Self.swing(t - 0.11, 9, period: 0.40, fade: 0.26)
                pose.tilt -= Self.swing(t - 0.11, 6, period: 0.46, fade: 0.28)
            case .dropLifted:
                pose.belly -= Self.swing(t, 8, period: 0.40, fade: 0.24)
                pose.tilt += Self.swing(t, 4.5, period: 0.46, fade: 0.26)
            }
        }
        pose.belly = Self.soft(pose.belly, limit: 20)
        pose.sway = Self.soft(pose.sway, limit: 16)
        pose.tilt = Self.soft(pose.tilt, limit: 11)
        return pose
    }

    /// Starts from rest, swings, and dies away.
    private static func swing(_ t: Double, _ size: Double, period: Double, fade: Double) -> CGFloat {
        t > 0 ? CGFloat(size * exp(-t / fade) * sin(2 * .pi * t / period)) : 0
    }

    /// Starts displaced by 1 and swings back.
    private static func letGo(_ t: Double, period: Double, fade: Double) -> CGFloat {
        CGFloat(exp(-t / fade) * cos(2 * .pi * t / period))
    }

    /// Water gives easily at first, then resists.
    private static func soft(_ value: CGFloat, limit: CGFloat) -> CGFloat {
        limit * tanh(value / limit)
    }
}

/// Lets the notch's content ride on the water, a little less than the glass.
struct RidesSlosh: ViewModifier {
    var slosh: NotchSlosh
    var enabled: Bool

    func body(content: Content) -> some View {
        TimelineView(.animation(paused: !(enabled && slosh.isMoving))) { context in
            let pose = enabled ? slosh.pose(at: context.date) : .still
            content.offset(x: pose.sway * 0.45, y: pose.belly * 0.3)
        }
    }
}
