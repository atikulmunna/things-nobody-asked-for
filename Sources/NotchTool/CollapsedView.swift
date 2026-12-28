import AppKit
import SwiftUI

/// The closed notch. With a live activity it grows black "wings" on either side of the
/// hardware notch.
struct CollapsedView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var nowPlaying: NowPlayingService
    @ObservedObject var agents: AgentMonitor
    @ObservedObject var calls: CallMonitor
    let namespace: Namespace.ID

    /// The session the wings describe: the first working one, else the one that just finished.
    private var activeSession: AgentSession? {
        agents.sessions.first(where: \.isWorking) ?? agents.codexSessions.first(where: \.isWorking) ?? agents.completion
    }

    private var showDone: Bool { agents.workingCount == 0 && agents.completion != nil }

    var body: some View {
        HStack(spacing: 0) {
            leading
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 14)
        .frame(height: model.notchSize.height)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: model.activity)
    }

    private var wingTransition: AnyTransition { .scale(scale: 0.4).combined(with: .opacity) }

    @ViewBuilder
    private var leading: some View {
        switch model.activity {
        case .none:
            EmptyView()
        case .music:
            ArtworkView(image: nowPlaying.artwork, size: 22, cornerRadius: 6, animatedFallback: true,
                        playing: nowPlaying.info.playing)
                .matchedGeometryEffect(id: "artwork", in: namespace)
                .transition(wingTransition)
        case .agent, .musicAndAgent:
            Group {
                if activeSession?.provider == .codex {
                    AgentMark(provider: .codex)
                        .frame(width: 15, height: 15)
                        .foregroundStyle(activeSession?.phase.color ?? .white)
                } else {
                    AgentSprite(working: agents.workingCount > 0)
                }
            }
            .transition(wingTransition)
        case .call:
            ZStack(alignment: .bottomTrailing) {
                if let icon = calls.icon {
                    Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                } else {
                    Image(systemName: "phone.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(.green)
                }
                Circle().fill(Color.green).frame(width: 6, height: 6).offset(x: 1, y: 1)
            }
            .transition(wingTransition)
        case .toast(let symbol, _, let success):
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(success ? Color.green : Color.orange)
                .symbolEffect(.bounce, value: symbol)
                .transition(wingTransition)
        }
    }

    /// Moving bars while music plays; a crossed-out speaker while it plays muted.
    @ViewBuilder
    private var musicIndicator: some View {
        Group {
            if nowPlaying.isMuted {
                Image(systemName: "speaker.slash.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            } else {
                EqualizerBars(color: nowPlaying.artworkColor.map { Color(nsColor: $0) } ?? .white,
                              playing: nowPlaying.info.playing)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .frame(width: 22, height: 14)
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: nowPlaying.isMuted)
    }

    @ViewBuilder
    private var trailing: some View {
        switch model.activity {
        case .none:
            EmptyView()
        case .music:
            musicIndicator
                .transition(wingTransition)
        case .agent:
            Group {
                if showDone {
                    DoneBadge()
                } else {
                    PhaseRing(phase: activeSession?.phase ?? .thinking)
                }
            }
            .transition(wingTransition)
        case .musicAndAgent:
            Group {
                if showDone {
                    DoneBadge()
                } else {
                    musicIndicator
                }
            }
            .transition(wingTransition)
        case .call:
            Group {
                if calls.isMicMuted {
                    Image(systemName: "mic.slash.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(red: 1, green: 0.38, blue: 0.36))
                } else if let call = calls.call {
                    CallTimer(start: call.startedAt)
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color.green)
                }
            }
            .transition(wingTransition)
        case .toast(_, let text, let success):
            Text(text)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(success ? Color.green : Color.orange)
                .lineLimit(1)
                .fixedSize()
                .transition(wingTransition)
        }
    }
}

/// Four bars that bounce while audio plays.
struct EqualizerBars: View {
    var color: Color
    var playing: Bool

    var body: some View {
        EqualizerLayer(color: color, playing: playing)
            .frame(width: EqualizerView.width, height: EqualizerView.height)
            .frame(maxHeight: .infinity)
    }
}

private struct EqualizerLayer: NSViewRepresentable {
    var color: Color
    var playing: Bool

    func makeNSView(context: Context) -> EqualizerView { EqualizerView() }

    func updateNSView(_ view: EqualizerView, context: Context) {
        view.configure(color: NSColor(color), playing: playing)
    }
}

/// Four bars bouncing to the music, as Core Animation loops the window server plays: animating
/// them in SwiftUI redrew the whole notch 24 times a second for as long as music played.
final class EqualizerView: NSView {
    static let barWidth: CGFloat = 3
    static let spacing: CGFloat = 2.5
    static let height: CGFloat = 14
    static let width = 4 * barWidth + 3 * spacing

    /// Each bar is two waves, the second 1.7 times as fast. The speeds (radians a second) are
    /// rounded to whole turns per loop so the 6-second loop repeats without a jump.
    private static let speeds: [Double] = [5.1, 7.3, 4.2, 6.4]
    private static let phases: [Double] = [0, 1.7, 3.1, 0.9]
    private static let loop: Double = 6
    private static let samplesPerSecond = 30.0
    private static let restHeight = max(3, height * 0.22)

    private let bars = (0..<4).map { _ in CAGradientLayer() }
    private var color: NSColor?
    private var playing = false
    private var animating = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        for bar in bars {
            bar.cornerRadius = Self.barWidth / 2
            bar.startPoint = CGPoint(x: 0.5, y: 1)
            bar.endPoint = CGPoint(x: 0.5, y: 0)
            bar.actions = ["bounds": NSNull(), "position": NSNull(), "colors": NSNull()]
            layer?.addSublayer(bar)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(color: NSColor, playing: Bool) {
        if color != self.color {
            self.color = color
            // Like SwiftUI's `color.gradient`: a little lighter at the top.
            let top = color.blended(withFraction: 0.18, of: .white) ?? color
            let bottom = color.blended(withFraction: 0.08, of: .black) ?? color
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for bar in bars { bar.colors = [top.cgColor, bottom.cgColor] }
            CATransaction.commit()
        }
        self.playing = playing
        update()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        animating = false
        update()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bar) in bars.enumerated() {
            bar.bounds = CGRect(x: 0, y: 0, width: Self.barWidth, height: Self.restHeight)
            bar.position = CGPoint(x: CGFloat(index) * (Self.barWidth + Self.spacing) + Self.barWidth / 2, y: bounds.midY)
        }
        CATransaction.commit()
    }

    private func update() {
        let animate = playing && window != nil
        guard animate != animating else { return }
        animating = animate
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bar) in bars.enumerated() {
            if animate {
                bar.add(Self.bounce(bar: index), forKey: "bounce")
            } else {
                bar.removeAnimation(forKey: "bounce")
            }
        }
        CATransaction.commit()
    }

    private static func bounce(bar: Int) -> CAAnimation {
        let turns1 = (speeds[bar] * loop / (2 * .pi)).rounded()
        let turns2 = (speeds[bar] * 1.7 * loop / (2 * .pi)).rounded()
        let count = Int(loop * samplesPerSecond)
        let values: [CGFloat] = (0...count).map { step in
            let t = Double(step) / Double(count) * loop
            let wave = (sin(2 * .pi * turns1 * t / loop + phases[bar])
                        + 0.5 * sin(2 * .pi * turns2 * t / loop + phases[bar] * 2)) / 1.5
            return max(3, height * (0.3 + 0.7 * (wave + 1) / 2))
        }
        let animation = CAKeyframeAnimation(keyPath: "bounds.size.height")
        animation.values = values
        animation.calculationMode = .linear
        animation.duration = loop
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        return animation
    }
}
