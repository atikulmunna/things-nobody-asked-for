import SwiftUI

/// The living droid: blinks when idle, looks around while scanning, gulps files and hops when done.
struct DroidView: View {
    enum Mood: Equatable { case idle, scanning, eating, happy, sorry }
    var mood: Mood
    /// When the current mood started.
    var since = Date.distantPast
    /// When it last swallowed something.
    var gulp = Date.distantPast
    /// Whether its eyes shine while it's scanning.
    var beams = false
    /// Extra pull on the eyes, such as toward the button when there is something to clean.
    var look = CGPoint.zero

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.theme) private var theme

    var body: some View {
        // Idle in a background window needs no frames at all.
        let paused = reduceMotion || (mood == .idle && activeState == .inactive)
        TimelineView(.animation(minimumInterval: mood == .idle ? 1 / 30 : nil, paused: paused)) { timeline in
            GeometryReader { proxy in
                // The open lid, raised arms and hops reach past the droid's own box, so draw on a larger canvas.
                // The light from its eyes reaches further still.
                let room = proxy.size.height * (beams ? 1.25 : 0.4)
                Canvas { context, size in
                    let pose = pose(at: timeline.date)
                    context.withCGContext { DroidArt.draw(pose, in: $0, rect: CGRect(origin: .zero, size: size).insetBy(dx: room, dy: room), palette: theme.palette) }
                }
                .padding(-room)
                .allowsHitTesting(false)
            }
        }
        .aspectRatio(DroidArt.box.width / DroidArt.box.height, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func pose(at date: Date) -> DroidPose {
        var pose = DroidPose()
        let t = date.timeIntervalSinceReferenceDate
        let age = max(0, date.timeIntervalSince(since))
        if reduceMotion {
            pose.eyes = mood == .happy ? .happy : mood == .sorry ? .sorry : .open
            pose.lid = mood == .eating ? 0.8 : 0
            pose.look = look
            pose.beam = beams && mood == .scanning ? 1 : 0
            return pose
        }
        // A blink every few seconds, sometimes a double one.
        let blink = t.truncatingRemainder(dividingBy: 4.3)
        if blink < 0.14 || (0.3..<0.42).contains(blink) && Int(t / 4.3) % 3 == 0 { pose.eyelids = 0.1 }

        switch mood {
        case .idle:
            pose.look = CGPoint(x: look.x + sin(t * 0.7) * 0.25, y: look.y + sin(t * 0.9) * 0.12)
            pose.squash = sin(t * 2.2) * 0.012
            pose.glow = 0.3 + 0.2 * (sin(t * 2.2) + 1) / 2
            pose.arms = 0.03 * (sin(t * 2.2) + 1)
        case .scanning:
            pose.look = CGPoint(x: sin(t * 3.4), y: 0.1)
            pose.glow = (sin(t * 11) + 1) / 2
            pose.squash = sin(t * 6.8) * 0.018
            pose.arms = 0.1
            if beams {
                pose.beam = min(1, age / 0.4)
                pose.beamSpread = 0.08 + 0.05 * sin(t * 1.9)
            }
        case .eating:
            let since = max(0, date.timeIntervalSince(gulp))
            // Snap shut on the bite, then open again for the next one.
            pose.lid = since < 0.08 ? 1 - since / 0.08 * 0.85 : min(1, 0.15 + (since - 0.08) * 6)
            pose.squash = exp(-since * 8) * sin(since * 26 + 0.6) * 0.16
            pose.look = CGPoint(x: sin(t * 2.5) * 0.4, y: -0.9)
            pose.glow = since < 0.25 ? 1 : 0.4
            pose.arms = 0.45 + 0.12 * sin(t * 9)
        case .happy:
            let energy = exp(-age * 0.9)
            let beat = abs(sin(age * 5.4))
            pose.eyes = .happy
            pose.hop = beat * 0.2 * energy
            pose.squash = (1 - min(1, beat * 4)) * 0.12 * energy
            pose.arms = 0.25 + 0.75 * energy + 0.08 * sin(t * 12) * energy
            pose.glow = 1
        case .sorry:
            pose.eyes = .sorry
            pose.look = CGPoint(x: sin(age * 16) * exp(-age * 3), y: 0.25)
            pose.glow = 0.1
        }
        return pose
    }
}

/// A burst of little squares and dots when a cleanup is finished.
struct Confetti: View {
    var since: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.theme) private var theme

    var body: some View {
        if !reduceMotion {
            TimelineView(.animation(paused: Date().timeIntervalSince(since) > 3)) { timeline in
                Canvas { context, size in
                    let t = timeline.date.timeIntervalSince(since)
                    let palette = theme.palette
                    let colors = [palette.lidBottom, palette.eye, palette.lidTop, palette.bodyBottom, DroidArt.color(0xFFFFFF)]
                    context.withCGContext { Self.draw(at: t, in: $0, size: size, colors: colors) }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    static func draw(at t: Double, in ctx: CGContext, size: CGSize, colors: [CGColor]) {
        guard t >= 0, t < 2.6 else { return }
        for index in 0..<70 {
            var random = SeededRandom(seed: UInt64(index + 1))
            let angle = -Double.pi / 2 + random.next(in: -1.15...1.15)
            let speed = random.next(in: 190...470)
            let drag = (1 - exp(-t * 2.1)) / 2.1
            let x = size.width / 2 + cos(angle) * speed * drag + sin(t * 5 + Double(index)) * 5
            let y = size.height * 0.46 + sin(angle) * speed * drag + 130 * t * t
            ctx.saveGState()
            ctx.setAlpha(min(1, (2.6 - t) / 0.8))
            ctx.translateBy(x: x, y: y)
            ctx.rotate(by: t * random.next(in: -9...9))
            // Turning in the air makes a flat piece look narrower and wider.
            let width = max(1.5, random.next(in: 5...9) * abs(cos(t * random.next(in: 3...8))))
            let radius = min(width / 2, index % 3 == 0 ? 3 : 1)
            ctx.addPath(CGPath(roundedRect: CGRect(x: -width / 2, y: -3, width: width, height: 6), cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.setFillColor(colors[index % colors.count])
            ctx.fillPath()
            ctx.restoreGState()
        }
    }
}

/// The same numbers every time, so a particle keeps its path from frame to frame.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 }
    mutating func next(in range: ClosedRange<Double>) -> Double {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return range.lowerBound + Double(state % 100_000) / 100_000 * (range.upperBound - range.lowerBound)
    }
}
