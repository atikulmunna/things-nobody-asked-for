import AppKit
import SwiftUI

struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    let cornerRadius: CGFloat
    /// Without artwork for a known track, show the animated cover instead of a plain note.
    var animatedFallback = false
    var playing = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if animatedFallback {
                AnimatedCover(size: size, playing: playing)
            } else {
                shape.fill(Color.primary.opacity(0.1))
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.38, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
    }
}

/// Stand-in cover when a player shares no artwork: a dark glass tile with a slow ribbon of thin
/// white sound waves (many strands moving together, with a soft glow), monochrome to sit with the
/// Liquid Glass. It flows only while music plays.
struct AnimatedCover: View {
    let size: CGFloat
    let playing: Bool

    /// Slows the motion down; lower is calmer.
    private static let speed = 0.42

    var body: some View {
        let small = size < 32
        let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
        Group {
            if small {
                // The closed notch's cover: its own layer, redrawn on its own, so the rest of the
                // notch isn't laid out and redrawn 15 times a second while music plays.
                SmallRibbon(playing: playing)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !playing)) { context in
                    let time = Self.time(context.date)
                    Canvas { canvas, area in
                        Self.drawRibbon(in: &canvas, area: area, time: time, small: small)
                    }
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18),
                                                 .init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                                         startPoint: .leading, endPoint: .trailing))
                }
            }
        }
        .background(LinearGradient(colors: [.black.opacity(0.3), .black.opacity(0.55)],
                                   startPoint: .top, endPoint: .bottom))
        .overlay(LinearGradient(colors: [.white.opacity(0.1), .clear], startPoint: .top, endPoint: .center))
        .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: small ? 0.5 : 0.8))
    }

    static func time(_ date: Date) -> Double {
        date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10_000) * speed
    }

    /// The small cover's four strands, brighter toward the middle, as Core Graphics paths.
    static func smallStrands(area: CGSize, time: Double) -> [(path: CGPath, opacity: Double)] {
        let strands = 4
        return (0..<strands).map { index in
            let centered = 1 - abs(Double(index) / Double(strands - 1) - 0.5) * 2
            return (wave(strand: index, of: strands, area: area, time: time).cgPath, 0.3 + 0.55 * centered)
        }
    }

    private static func drawRibbon(in canvas: inout GraphicsContext, area: CGSize, time: Double, small: Bool) {
        let strands = small ? 4 : 12
        let paths = (0..<strands).map { wave(strand: $0, of: strands, area: area, time: time) }

        // Soft glow behind the lines, like the haze around the strands.
        if !small {
            canvas.drawLayer { layer in
                layer.addFilter(.blur(radius: area.width * 0.06))
                for path in paths {
                    layer.stroke(path, with: .color(.white.opacity(0.16)), lineWidth: area.width * 0.05)
                }
            }
        }
        // The strands: brighter toward the middle of the bundle.
        for (index, path) in paths.enumerated() {
            let centered = 1 - abs(Double(index) / Double(max(1, strands - 1)) - 0.5) * 2
            canvas.stroke(path, with: .color(.white.opacity(0.3 + 0.55 * centered)),
                          lineWidth: small ? 0.6 : 0.7)
        }
    }

    /// One strand: a shared slow swell (so the bundle moves together) plus per-strand detail and a
    /// little jitter, under an envelope that drifts along the ribbon.
    private static func wave(strand: Int, of strands: Int, area: CGSize, time t: Double) -> Path {
        let spread = Double(strand) / Double(max(1, strands - 1)) - 0.5
        // Fixed pseudo-random phases per strand, so the strands tangle instead of moving in step.
        func seed(_ k: Double) -> Double { (sin(Double(strand) * 12.9898 + k * 78.233) * 43758.5453).truncatingRemainder(dividingBy: 1) * 2 * .pi }
        let mid = area.height / 2
        let height = Double(area.height)
        let steps = max(16, Int(area.width * 1.5))
        var path = Path()
        for step in 0...steps {
            let u = Double(step) / Double(steps)
            let envelope = (0.3 + 0.7 * sin(u * .pi)) * (0.72 + 0.28 * sin(u * 4.1 - t * 0.9 + 1.3))
            let shared = 0.5 * sin(u * 6.5 + t * 1.1) + 0.3 * sin(u * 12.5 - t * 1.6 + 0.8)
                + 0.35 * sin(u * 3.4 - t * 0.7 + 2)
            let detail = 0.3 * sin(u * 17 + t * 1.25 + seed(1)) + 0.2 * sin(u * 31 - t * 1.9 + seed(2))
            let jitter = 0.12 * sin(u * 53 + t * 2.9 + seed(3)) + 0.07 * sin(u * 89 - t * 3.6 + seed(4))
            let y = Double(mid) + height * 0.24 * envelope * (shared + spread * 0.8 + detail + jitter)
            let point = CGPoint(x: CGFloat(u) * area.width, y: CGFloat(y))
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

private struct SmallRibbon: NSViewRepresentable {
    var playing: Bool

    func makeNSView(context: Context) -> SmallRibbonView { SmallRibbonView() }

    func updateNSView(_ view: SmallRibbonView, context: Context) {
        view.playing = playing
    }
}

/// AnimatedCover's strands at notch size, drawn 15 times a second into this view's layer only.
final class SmallRibbonView: NSView {
    var playing = false {
        didSet { if playing != oldValue { updateTimer() } }
    }
    private var timer: Timer?
    private let fade = CAGradientLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        // Fades the strands out at both ends.
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        fade.locations = [0, 0.18, 0.82, 1]
        layer?.mask = fade
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateTimer()
        needsDisplay = true
    }

    private func updateTimer() {
        let run = playing && window != nil
        if !run {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let timer = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.needsDisplay = true }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setLineWidth(0.6)
        context.setLineJoin(.round)
        for strand in AnimatedCover.smallStrands(area: bounds.size, time: AnimatedCover.time(Date())) {
            context.addPath(strand.path)
            context.setStrokeColor(NSColor.white.withAlphaComponent(strand.opacity).cgColor)
            context.strokePath()
        }
    }
}

/// Small glass badge with a crossed-out speaker: the track plays, but muted.
struct MuteBadge: View {
    let size: CGFloat
    var help = "Playing muted"

    var body: some View {
        Image(systemName: "speaker.slash.fill")
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .liquidGlass(in: Circle(), darken: 0.45)
            .help(help)
    }
}

/// Round icon button with a soft hover and press response.
struct IconButton: View {
    let symbol: String
    var pointSize: CGFloat = 16
    var box: CGFloat = 32
    /// A soft round platter even when not hovered (tool buttons, not transport controls).
    var filled = false
    /// Bounce the symbol on each click, for instant feedback on actions with a delayed result.
    var bounceOnTap = false
    let action: () -> Void

    @State private var hovering = false
    @State private var taps = 0

    var body: some View {
        switch ButtonLook.current {
        case .glass:
            if #available(macOS 26, *) {
                Button(action: tap) { glyph(weight: .medium).frame(width: box - 8, height: box - 8) }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
            } else {
                classic
            }
        case .plain:
            Button(action: tap) { glyph(weight: .medium).frame(width: box, height: box).contentShape(Circle()) }
                .buttonStyle(PlainSymbolStyle(hovering: hovering))
                .trackHover($hovering)
        case .classic:
            classic
        }
    }

    private var classic: some View {
        Button(action: tap) {
            glyph(weight: .semibold)
                .frame(width: box, height: box)
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle(hovering: hovering, resting: filled ? 0.09 : 0))
        .trackHover($hovering)
    }

    private func tap() {
        if bounceOnTap { taps += 1 }
        action()
    }

    private func glyph(weight: Font.Weight) -> some View {
        Image(systemName: symbol)
            .symbolRenderingMode(.hierarchical)
            .font(.system(size: pointSize, weight: weight))
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce.byLayer, value: taps)
    }
}

/// How the notch's icon buttons look: bare symbols, like Control Center's Now Playing.
/// `GLASSNOTCH_BUTTONS=classic|glass` shows the earlier platters or macOS 26's glass buttons instead.
enum ButtonLook {
    case classic, glass, plain
    static let current: ButtonLook = {
        switch ProcessInfo.processInfo.environment["GLASSNOTCH_BUTTONS"] {
        case "glass": .glass
        case "classic": .classic
        default: .plain
        }
    }()
}

/// Like the Now Playing controls in Control Center: a bare symbol, with Liquid Glass under it only
/// while the pointer is over it, and dimming (not shrinking) while pressed.
struct PlainSymbolStyle: ButtonStyle {
    var hovering: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .opacity(configuration.isPressed ? 0.55 : 1)
            .background {
                if hovering { Circle().fill(.clear).liquidGlass(in: Circle()).transition(.opacity) }
            }
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.18), value: hovering)
    }
}

struct PressableStyle: ButtonStyle {
    var hovering: Bool
    /// Platter opacity when neither hovered nor pressed.
    var resting: Double = 0

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .background(
                Circle().fill(Color.primary.opacity(configuration.isPressed ? 0.22 : (hovering ? max(0.14, resting + 0.07) : resting)))
            )
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

extension View {
    /// Liquid Glass in `shape` on macOS 26+, a frosted material platter before.
    @ViewBuilder
    func liquidGlass<S: Shape>(in shape: S, interactive: Bool = false, darken: Double = 0) -> some View {
        if #available(macOS 26, *), !GlassSupport.forceFallback {
            let base: Glass = darken > 0 ? .regular.tint(.black.opacity(darken)) : .regular
            self.glassEffect(base.interactive(interactive), in: shape)
        } else {
            self
                .background(shape.fill(Color.black.opacity(darken)))
                .background(shape.fill(.ultraThinMaterial))
                .overlay(shape.stroke(Color.white.opacity(0.14), lineWidth: 0.5))
        }
    }

    /// The prominent glass button style on macOS 26+, the standard prominent style before.
    @ViewBuilder
    func prominentGlassButton() -> some View {
        if #available(macOS 26, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }

    /// Shows the pointing-hand cursor while the pointer is over this view.
    func pointingHandCursor() -> some View {
        modifier(PointingHandCursor())
    }

    /// Hover tracking that also catches a pointer that is already inside the view when it appears
    /// (or when a view is inserted under it): any movement counts, not just entering. Plain
    /// `onHover` only reacts to entering, so controls under a resting pointer stayed inactive.
    func trackHover(_ hovering: Binding<Bool>, animation: Animation? = nil) -> some View {
        onContinuousHover { phase in
            let inside: Bool
            switch phase {
            case .active: inside = true
            case .ended: inside = false
            }
            guard hovering.wrappedValue != inside else { return }
            if let animation {
                withAnimation(animation) { hovering.wrappedValue = inside }
            } else {
                hovering.wrappedValue = inside
            }
        }
    }
}

/// Groups glass shapes so they can blend and morph together (macOS 26+); a plain container before.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        if #available(macOS 26, *), !GlassSupport.forceFallback {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// Debug-only backdrop (see GLASSNOTCH_BACKDROP).
struct DebugBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [.pink, .orange, .yellow, .green, .teal, .blue, .purple],
                           startPoint: .leading, endPoint: .trailing)
            VStack(spacing: 6) {
                ForEach(0..<9, id: \.self) { row in
                    Text(String(repeating: "Liquid Glass refraction test  ", count: 6))
                        .font(.system(size: 18, weight: .heavy))
                        .foregroundStyle(row.isMultiple(of: 2) ? Color.white : Color.black)
                        .fixedSize()
                }
            }
        }
    }
}

private struct PointingHandCursor: ViewModifier {
    @State private var inside = false

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    inside = true
                    // Set on every move: the hosting view may reset the cursor between moves.
                    NSCursor.pointingHand.set()
                case .ended:
                    inside = false
                    NSCursor.arrow.set()
                }
            }
            .onDisappear {
                if inside { NSCursor.arrow.set() }
            }
    }
}

/// Lets GlassNotch change the mouse cursor while another app is active. The notch panel never
/// takes focus, so GlassNotch stays a background app, and macOS ignores cursor changes from
/// background apps unless their connection opts in. Private CoreGraphics call, looked up at
/// runtime; if it is missing, cursors simply stay as they are.
enum BackgroundCursor {
    static func enable() {
        typealias DefaultConnection = @convention(c) () -> Int32
        typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let anyImage = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let connectionSymbol = dlsym(anyImage, "_CGSDefaultConnection"),
              let setSymbol = dlsym(anyImage, "CGSSetConnectionProperty") else { return }
        let connection = unsafeBitCast(connectionSymbol, to: DefaultConnection.self)()
        _ = unsafeBitCast(setSymbol, to: SetProperty.self)(connection, connection,
                                                            "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }
}
