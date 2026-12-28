import SwiftUI
import UniformTypeIdentifiers

// MARK: - Now playing

struct MediaPage: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var nowPlaying: NowPlayingService
    let namespace: Namespace.ID

    private let artworkSize: CGFloat = 52
    @State private var coverHovering = false
    @State private var drop = DropMotion()
    /// The cover gives a little when the drop lands on it.
    @State private var coverDips = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Debug aid (`GLASSNOTCH_SHOW_ACTIONS=1`): show the cover's play/pause without hovering.
    private static let alwaysShowCoverButton = ProcessInfo.processInfo.environment["GLASSNOTCH_SHOW_ACTIONS"] != nil

    var body: some View {
        let info = nowPlaying.info
        let silenced = nowPlaying.isSilenced
        // A player macOS won't let us pause can be silenced instead; paused, there's nothing to do.
        let coverActs = info.hasContent && (nowPlaying.canControl || info.playing || silenced)
        let coverSymbol = nowPlaying.canControl ? (info.playing ? "pause.fill" : "play.fill")
            : silenced ? "speaker.wave.2.fill" : "speaker.slash.fill"
        HStack(spacing: 12) {
            // The cover plays and pauses; the player's badge in its corner opens the player.
            Button(action: nowPlaying.canControl ? nowPlaying.togglePlayPause : nowPlaying.toggleSilence) {
                ArtworkView(image: nowPlaying.artwork, size: artworkSize, cornerRadius: 13,
                            animatedFallback: info.hasContent, playing: info.playing)
                    .matchedGeometryEffect(id: "artwork", in: namespace)
                    .overlay {
                        ZStack {
                            DropRipples(motion: drop)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                            // Liquid Glass play/pause: always there while paused, on hover while
                            // playing, and until it has finished moving after a resume.
                            if coverActs && (coverHovering || !info.playing || silenced || drop.isMoving || Self.alwaysShowCoverButton) {
                                WaterDrop(symbol: coverSymbol, motion: drop)
                                    // A drop falling onto the cover brings its own movement in.
                                    .transition(.asymmetric(
                                        insertion: coverHovering ? .scale(scale: 0.6).combined(with: .opacity) : .opacity,
                                        removal: .scale(scale: 0.6).combined(with: .opacity)))
                            }
                        }
                    }
                    .scaleEffect(coverDips ? 0.95 : 1)
                    .animation(.spring(response: 0.3, dampingFraction: 0.75), value: coverHovering)
                    .animation(.spring(response: 0.3, dampingFraction: 0.75), value: coverSymbol)
                    .scaleEffect(nowPlaying.isSkipping ? 0.9 : 1)
                    .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!coverActs)
            .trackHover($coverHovering)
            .help(nowPlaying.canControl ? (info.playing ? "Pause" : "Play") : silenced ? "Turn the sound back on" : "Silence")
            .overlay(alignment: .topLeading) {
                // Outside the cover's own button, so it takes clicks. A silenced app can become the
                // current player, whose controls have no speaker: this brings the sound back.
                Group {
                    if silenced {
                        Button(action: nowPlaying.toggleSilence) {
                            MuteBadge(size: 20, help: "Turn the sound back on")
                                .padding(5)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .pointingHandCursor()
                        .offset(x: -11, y: -11)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                    } else if nowPlaying.isMuted {
                        MuteBadge(size: 18)
                            .offset(x: -5, y: -5)
                            .allowsHitTesting(false)
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: silenced)
                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: nowPlaying.isMuted)
            }
            .overlay(alignment: .bottomTrailing) {
                if let icon = nowPlaying.sourceIcon {
                    Button(action: nowPlaying.openSourceApp) {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                    .offset(x: 5, y: 5)
                    .help(nowPlaying.sourceName.map { "Open \($0)" } ?? "")
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                // Skipping dims and nudges the title at once; the next title pushes in from the
                // side of the button that was pressed when the player reports it.
                let forward = nowPlaying.lastSkip == .forward
                VStack(alignment: .leading, spacing: 0) {
                    Text(info.hasContent ? info.title : "Not playing")
                        .font(.system(size: 13, weight: .semibold))
                    if silenced {
                        Button(action: nowPlaying.toggleSilence) {
                            Text("Silenced · \(Text("Turn sound on").fontWeight(.semibold).foregroundStyle(.primary))")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .padding(.top, 1)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .pointingHandCursor()
                        .help("Turn \(nowPlaying.sourceName ?? "the app")’s sound back on")
                    } else {
                        Text(subtitle(info))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .padding(.top, 1)
                    }
                }
                .id("\(nowPlaying.shownPID ?? 0)|\(info.title)")
                .transition(.asymmetric(insertion: .push(from: forward ? .trailing : .leading),
                                        removal: .opacity))
                .opacity(nowPlaying.isSkipping ? 0.4 : 1)
                .offset(x: nowPlaying.isSkipping ? (forward ? -8 : 8) : 0)
                Spacer(minLength: 2)
                ProgressRow(nowPlaying: nowPlaying)
            }
            .lineLimit(1)
            .frame(height: artworkSize)
            .clipped()
        }
        .onChange(of: DropTrigger(player: nowPlaying.shownPID, playing: info.playing, hasContent: info.hasContent)) { old, new in
            // Pausing and resuming move the drop; swiping to a player that's paused doesn't.
            if old.player == new.player, old.playing != new.playing, new.hasContent { moveDrop(new.playing ? .lifting : .landing) }
        }
        .offset(x: model.swipeOffset)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if nowPlaying.players.count > 1 {
                PlayerDots(nowPlaying: nowPlaying).offset(y: 11)
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.8), value: nowPlaying.isSkipping)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: info.title)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: nowPlaying.shownPID)
    }

    private struct DropTrigger: Equatable {
        var player: Int?
        var playing: Bool
        var hasContent: Bool
    }

    private func moveDrop(_ kind: DropMotion.Kind) {
        guard !reduceMotion else { return }
        model.touch(kind == .landing ? .dropLanded : .dropLifted)
        let start = Date()
        drop = DropMotion(kind: kind, start: start, isMoving: true)
        Task { @MainActor in
            if kind == .landing { try? await Task.sleep(for: .milliseconds(90)) }
            withAnimation(.easeOut(duration: 0.09)) { coverDips = true }
            try? await Task.sleep(for: .milliseconds(95))
            withAnimation(.spring(response: 0.36, dampingFraction: 0.42)) { coverDips = false }
            try? await Task.sleep(for: .seconds(DropMotion.duration - 0.18))
            // A newer pause or resume keeps going.
            if drop.start == start {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { drop.isMoving = false }
            }
        }
    }

    private func subtitle(_ info: NowPlayingInfo) -> String {
        guard info.hasContent else { return "Play something to control it here" }
        return info.artist.isEmpty ? (nowPlaying.sourceName ?? " ") : info.artist
    }
}

/// One dot per player, the one on show stretched. Swipe with two fingers, or click a dot.
struct PlayerDots: View {
    @ObservedObject var nowPlaying: NowPlayingService

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(nowPlaying.players.enumerated()), id: \.element.id) { index, player in
                let shown = player.pid == nowPlaying.shownPID
                Button {
                    let from = nowPlaying.players.firstIndex { $0.pid == nowPlaying.shownPID } ?? 0
                    nowPlaying.showPlayer(player.pid, from: index > from ? .forward : .backward)
                } label: {
                    Capsule()
                        .fill(Color.primary.opacity(shown ? 0.85 : player.info.playing ? 0.45 : 0.22))
                        .frame(width: shown ? 13 : 5, height: 5)
                        .padding(.horizontal, 3)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(player.name ?? player.appID)
            }
        }
    }
}

struct ProgressRow: View {
    @ObservedObject var nowPlaying: NowPlayingService

    var body: some View {
        let info = nowPlaying.info
        let seekable = info.hasContent && info.duration > 0
        // Redraws continuously while playing so the wave flows and the fill moves smoothly.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !(seekable && info.playing))) { context in
            let elapsed = info.elapsed(at: context.date)
            HStack(spacing: 8) {
                Text(seekable ? Self.format(elapsed) : "--:--")
                    .frame(minWidth: 26, alignment: .leading)
                WaveScrubBar(progress: seekable ? elapsed / info.duration : 0,
                             time: context.date.timeIntervalSinceReferenceDate,
                             playing: seekable && info.playing,
                             enabled: seekable,
                             tint: nowPlaying.artworkColor.map { Color(nsColor: $0) } ?? .white) { fraction in
                    nowPlaying.seek(to: fraction * info.duration)
                }
                .allowsHitTesting(nowPlaying.canControl)
                Text(seekable ? "-" + Self.format(max(0, info.duration - elapsed)) : "--:--")
                    .frame(minWidth: 30, alignment: .trailing)
            }
            .font(.system(size: 9.5, weight: .medium).monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    static func format(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// Seek bar in the style of One UI's now playing bar: the played part is a wave that flows while
/// music plays and settles into a straight line when paused or while dragging.
struct WaveScrubBar: View {
    var progress: Double
    /// Drives the wave's motion (seconds; only its change matters).
    var time: TimeInterval
    var playing: Bool
    var enabled: Bool
    var tint: Color
    var onSeek: (Double) -> Void

    @State private var dragFraction: Double?
    @State private var hovering = false

    private static let wavelength: CGFloat = 17
    private static let amplitude: CGFloat = 2.3
    /// Seconds for the wave to travel one wavelength.
    private static let period: Double = 1.3

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let mid = geometry.size.height / 2
            let fraction = min(1, max(0, dragFraction ?? progress))
            let dragging = dragFraction != nil
            let active = enabled && (hovering || dragging)
            let lineWidth: CGFloat = active ? 4 : 3
            let x = width * fraction
            let phase = (time / Self.period).truncatingRemainder(dividingBy: 1) * 2 * .pi
            let waving = playing && !dragging

            ZStack(alignment: .topLeading) {
                // Remaining part: a flat line from the thumb to the end.
                Path { path in
                    path.move(to: CGPoint(x: x, y: mid))
                    path.addLine(to: CGPoint(x: width, y: mid))
                }
                .stroke(Color.primary.opacity(0.2), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))

                if enabled {
                    WaveLine(length: x, wavelength: Self.wavelength,
                             amplitude: waving ? Self.amplitude : 0, phase: phase)
                        .stroke(tint.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                        .animation(.spring(response: 0.55, dampingFraction: 0.75), value: waving)

                    Capsule()
                        .fill(tint)
                        .shadow(color: .black.opacity(0.25), radius: 1.5)
                        .frame(width: active ? 5 : 4, height: active ? 15 : 12)
                        .position(x: x, y: mid)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        NSCursor.pointingHand.set()
                        dragFraction = min(1, max(0, value.location.x / max(1, width)))
                    }
                    .onEnded { value in
                        onSeek(min(1, max(0, value.location.x / max(1, width))))
                        dragFraction = nil
                    }
            )
            .allowsHitTesting(enabled)
            .trackHover($hovering)
            .pointingHandCursor()
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: active)
        }
        .frame(height: 16)
        .opacity(enabled ? 1 : 0.6)
    }
}

/// A sine wave from x = 0 to `length`, easing into a flat line at its end so it meets the thumb.
/// Only the amplitude animates; the phase is set every frame.
struct WaveLine: Shape {
    var length: CGFloat
    var wavelength: CGFloat
    var amplitude: CGFloat
    var phase: Double

    var animatableData: CGFloat {
        get { amplitude }
        set { amplitude = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let end = min(length, rect.width)
        guard end > 0 else { return path }
        let mid = rect.midY
        let taper = wavelength / 2
        func point(_ x: CGFloat) -> CGPoint {
            let fade = min(1, (end - x) / taper, x / taper + 0.35)
            let angle = Double(x / wavelength) * 2 * .pi - phase
            return CGPoint(x: x, y: mid + amplitude * max(0, fade) * CGFloat(sin(angle)))
        }
        path.move(to: point(0))
        var x: CGFloat = 0
        while x < end {
            x = min(end, x + 1)
            path.addLine(to: point(x))
        }
        return path
    }
}

// MARK: - Call

/// Shown on the Now Playing page while a call is in progress.
struct CallPage: View {
    @ObservedObject var calls: CallMonitor
    let call: ActiveCall

    var body: some View {
        HStack(spacing: 12) {
            Button(action: calls.showApp) {
                Group {
                    if let icon = calls.icon {
                        Image(nsImage: icon).resizable()
                    } else {
                        Image(systemName: "phone.fill").font(.system(size: 22)).foregroundStyle(.green)
                    }
                }
                .frame(width: 48, height: 48)
            }
            .buttonStyle(.plain)
            .help("Show \(call.appName)")

            VStack(alignment: .leading, spacing: 3) {
                Text(call.appName)
                    .font(.system(size: 13, weight: .semibold))
                HStack(spacing: 4) {
                    Text("On a call ·")
                    CallTimer(start: call.startedAt)
                }
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(.secondary)
                Label(calls.isMicMuted ? "Your microphone is muted" : "Microphone on",
                      systemImage: calls.isMicMuted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(calls.isMicMuted ? Color(red: 1, green: 0.4, blue: 0.38) : Color.green)
                    .contentTransition(.symbolEffect(.replace))
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
    }
}

/// "12:04", or "1h02" past an hour, counting up from `start`.
struct CallTimer: View {
    let start: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = max(0, Int(context.date.timeIntervalSince(start)))
            Text(seconds >= 3600
                 ? String(format: "%dh%02d", seconds / 3600, (seconds % 3600) / 60)
                 : String(format: "%d:%02d", seconds / 60, seconds % 60))
        }
    }
}

// MARK: - Clipboard

/// Recent clipboard items as a vertical list of Liquid Glass cards. Rows near the edges shrink,
/// blur and fade as they scroll, and new items spring in at the top.
struct ClipboardPage: View {
    @ObservedObject var clipboard: ClipboardMonitor

    var body: some View {
        if clipboard.items.isEmpty {
            EmptyHint(symbol: "doc.on.clipboard", text: "Copied text and images show up here")
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                GlassGroup(spacing: 6) {
                    LazyVStack(spacing: 6) {
                        ForEach(clipboard.items) { item in
                            ClipRow(item: item, onUse: { await clipboard.use(item) }, onRemove: { clipboard.remove(item) })
                                .transition(.asymmetric(insertion: .scale(scale: 0.85, anchor: .top).combined(with: .opacity),
                                                        removal: .scale(scale: 0.9).combined(with: .opacity)))
                                .scrollTransition(.interactive, axis: .vertical) { content, phase in
                                    content
                                        .scaleEffect(phase.isIdentity ? 1 : 0.93)
                                        .opacity(phase.isIdentity ? 1 : 0.35)
                                        .blur(radius: phase.isIdentity ? 0 : 1.5)
                                }
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 2)
                }
            }
            .scrollClipDisabled()
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                                         .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .animation(.spring(response: 0.42, dampingFraction: 0.8), value: clipboard.items.map(\.id))
        }
    }
}

struct ClipRow: View {
    let item: ClipboardMonitor.Item
    /// Pastes the item where the cursor is, or copies it; returns true when it pasted.
    let onUse: () async -> Bool
    let onRemove: () -> Void

    private enum Feedback { case copied, pasted }

    @State private var hovering = false
    @State private var feedback: Feedback?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        let look = ClipLook(item)
        HStack(spacing: 10) {
            leading(look)
            VStack(alignment: .leading, spacing: 1.5) {
                title(look)
                if let subtitle = look.subtitle {
                    Text(subtitle)
                        .font(.system(size: 10.5, design: look.monospaced ? .monospaced : .default))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(look.truncateHead ? .head : .middle)
                }
            }
            Spacer(minLength: 6)
            trailing
        }
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .padding(.vertical, 5)
        .frame(minHeight: 40)
        .contentShape(shape)
        .liquidGlass(in: shape, interactive: true)
        .onTapGesture {
            Task { @MainActor in
                let pasted = await onUse()
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { feedback = pasted ? .pasted : .copied }
                try? await Task.sleep(for: .milliseconds(900))
                withAnimation(.easeOut(duration: 0.2)) { feedback = nil }
            }
        }
        .trackHover($hovering, animation: .easeOut(duration: 0.15))
        .help("Click to paste where you're typing, or to copy")
    }

    private func title(_ look: ClipLook) -> some View {
        Text(look.title)
            .font(.system(size: 12, weight: look.boldTitle ? .semibold : .regular, design: look.monospaced ? .monospaced : .default))
            .lineLimit(look.subtitle == nil ? 2 : 1)
            .truncationMode(look.isName ? .middle : .tail)
    }

    @ViewBuilder
    private func leading(_ look: ClipLook) -> some View {
        switch look.badge {
        case .thumbnail(let image):
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
        case .icon(let image):
            Image(nsImage: image)
                .resizable()
                .frame(width: 30, height: 30)
                .frame(width: 34, height: 34)
        case .swatch(let color):
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: color))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5))
                .frame(width: 26, height: 26)
                .frame(width: 34, height: 34)
        case .symbol(let name, let tint):
            Image(systemName: name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint ?? .secondary)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill((tint ?? .primary).opacity(0.14)))
                .frame(width: 34, height: 34)
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if let feedback {
            Label(feedback == .pasted ? "Pasted" : "Copied", systemImage: "checkmark")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(AgentPhase.done.color)
                .transition(.scale.combined(with: .opacity))
        } else if hovering {
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Remove")
            .transition(.scale.combined(with: .opacity))
        } else {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text(Self.age(of: item.date, now: context.date))
            }
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(.tertiary)
                .fixedSize()
        }
    }

    /// "now", "4m", "2h", "3d".
    static func age(of date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        if seconds < 86400 { return "\(Int(seconds / 3600))h" }
        return "\(Int(seconds / 86400))d"
    }
}

/// How a clipboard entry is shown: links, file paths, colours and code are recognised, so each
/// reads at a glance; plain text shows the app it came from.
struct ClipLook {
    enum Badge {
        case thumbnail(NSImage)
        case icon(NSImage)
        case swatch(NSColor)
        case symbol(String, Color?)
    }

    var badge: Badge
    var title: String
    var subtitle: String?
    var boldTitle = false
    var monospaced = false
    /// Folders keep their end in view ("…/Desktop"), the rest their middle.
    var truncateHead = false
    /// A file name or site, cut in the middle when too long (sentences are cut at the end).
    var isName = false

    init(_ item: ClipboardMonitor.Item) {
        let app = item.sourceBundleID.flatMap(Self.appIcon)
        switch item.content {
        case .image(let image):
            badge = .thumbnail(image)
            title = item.sourceBundleID == "com.apple.screenshot.launcher" ? "Screenshot" : "Image"
            subtitle = item.pixelSize.map { "\(Int($0.width)) × \(Int($0.height))" }
        case .files(let urls):
            badge = .icon(NSWorkspace.shared.icon(forFile: urls[0].path))
            title = urls[0].lastPathComponent
            subtitle = urls.count > 1 ? "and \(urls.count - 1) more" : Self.folder(of: urls[0])
            truncateHead = urls.count == 1
            isName = true
        case .text(let raw):
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let single = !text.contains(where: \.isNewline)
            if single, !text.contains(" "), let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
               let host = url.host(percentEncoded: false) {
                badge = .symbol("link", .blue)
                title = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
                let rest = url.absoluteString.components(separatedBy: host).dropFirst().joined(separator: host)
                subtitle = rest.isEmpty || rest == "/" ? nil : rest
                boldTitle = true
                isName = true
            } else if single, text.hasPrefix("/") || text.hasPrefix("~/"),
                      FileManager.default.fileExists(atPath: (text as NSString).expandingTildeInPath) {
                let url = URL(fileURLWithPath: (text as NSString).expandingTildeInPath)
                badge = .icon(NSWorkspace.shared.icon(forFile: url.path))
                title = url.lastPathComponent
                subtitle = Self.folder(of: url)
                truncateHead = true
                isName = true
            } else if single, let color = Self.color(text) {
                badge = .swatch(color)
                title = text.uppercased()
                subtitle = "Colour"
                monospaced = true
            } else if Self.looksLikeCode(text) {
                let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                badge = app.map(Badge.icon) ?? .symbol("chevron.left.forwardslash.chevron.right", nil)
                title = lines.first ?? text
                subtitle = lines.count > 1 ? lines[1] : nil
                monospaced = true
            } else {
                badge = app.map(Badge.icon) ?? .symbol("text.alignleft", nil)
                title = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
            }
        }
    }

    /// "~/Desktop" for a file on the Desktop.
    private static func folder(of url: URL) -> String {
        (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    /// #RRGGBB or #RGB, with or without the #.
    private static func color(_ text: String) -> NSColor? {
        var hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard hex.count == 3 || hex.count == 6, hex.allSatisfy(\.isHexDigit), text.hasPrefix("#") || hex.count == 6 else { return nil }
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard let value = UInt32(hex, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    private static func looksLikeCode(_ text: String) -> Bool {
        let lines = text.components(separatedBy: .newlines)
        guard lines.count > 1 else { return false }
        let marks = ["{", "}", ";", "=>", "->", "func ", "let ", "const ", "def ", "import ", "</"]
        let hits = marks.filter { text.contains($0) }.count
        let indented = lines.filter { $0.hasPrefix("    ") || $0.hasPrefix("\t") }.count
        return hits >= 2 || indented >= 2
    }

    private static var icons: [String: NSImage] = [:]

    /// The app's icon, looked up once.
    private static func appIcon(_ bundleID: String) -> NSImage? {
        if let icon = icons[bundleID] { return icon }
        guard bundleID != "com.apple.screenshot.launcher",
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons[bundleID] = icon
        return icon
    }
}

// MARK: - Agents

/// The selected Claude Code session (what it is doing, steps, files) and the plan usage limits.
struct AgentsPage: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var agents: AgentMonitor
    @ObservedObject var usage: ClaudeUsageService

    private var list: [AgentSession] { agents.sessions(for: model.agentProvider) }

    private var session: AgentSession? {
        if let id = model.selectedAgentID, let match = list.first(where: { $0.id == id }) { return match }
        return list.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let session {
                AgentCard(session: session)
                    .id(session.id)
                    .transition(.liquid)
            } else {
                HStack(spacing: 8) {
                    if model.agentProvider == .codex {
                        AgentMark(provider: .codex).frame(width: 15, height: 15).foregroundStyle(.secondary)
                    } else {
                        AgentSprite(working: false, pixel: 1.4)
                    }
                    Text("No \(model.agentProvider.name) sessions in the last 20 minutes")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if model.agentProvider == .codex {
                CodexUsageRow(limits: agents.codexLimits)
            } else {
                UsageRow(usage: usage)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.38, dampingFraction: 0.8), value: session?.id)
        .animation(.spring(response: 0.38, dampingFraction: 0.8), value: model.agentProvider)
    }
}

struct AgentCard: View {
    let session: AgentSession

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                if session.provider == .codex {
                    AgentMark(provider: .codex)
                        .frame(width: 14, height: 14)
                        .foregroundStyle(session.isWorking ? session.phase.color : .secondary)
                } else {
                    AgentSprite(working: session.isWorking, pixel: 1.3)
                }
                Text(session.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 6)
                if let model = session.modelName {
                    Text(model)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                }
                PhaseBadge(phase: session.phase)
                    .fixedSize()
            }
            .frame(height: 18)

            HStack(spacing: 7) {
                Image(systemName: session.phase.symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(session.phase.color)
                    .frame(width: 14)
                Text(session.action)
                    .font(.system(size: 11).monospaced())
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                Text("\(session.steps) steps · \(session.filesEdited) \(session.filesEdited == 1 ? "file" : "files")")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07)))
        }
    }
}

/// Codex's 5-hour and weekly limits, as its session files record them.
struct CodexUsageRow: View {
    let limits: CodexLimits?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if let limits {
                HStack(spacing: 14) {
                    UsageBar(label: "5h", fraction: limits.fiveHour.map { $0.usedPercent / 100 },
                             resetText: UsageRow.shortReset(limits.fiveHour?.resetsAt, now: context.date))
                    UsageBar(label: "Week", fraction: limits.week.map { $0.usedPercent / 100 },
                             resetText: UsageRow.dayReset(limits.week?.resetsAt, now: context.date))
                }
            } else {
                Label("Codex's usage limits appear after its next reply", systemImage: "gauge.with.dots.needle.33percent")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(height: 14)
    }
}

/// 5-hour and weekly plan usage, or a prompt to connect them.
struct UsageRow: View {
    @ObservedObject var usage: ClaudeUsageService

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if !usage.isConnected {
                Button(action: usage.connect) {
                    Label("Show your 5-hour and weekly usage limits", systemImage: "gauge.with.dots.needle.33percent")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if usage.fiveHour == nil && usage.sevenDay == nil {
                Label("Usage limits appear after Claude's next reply", systemImage: "gauge.with.dots.needle.33percent")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 14) {
                    UsageBar(label: "5h", fraction: usage.fraction(of: usage.fiveHour, now: context.date),
                             resetText: Self.shortReset(usage.fiveHour?.resetsAt, now: context.date))
                    UsageBar(label: "Week", fraction: usage.fraction(of: usage.sevenDay, now: context.date),
                             resetText: Self.dayReset(usage.sevenDay?.resetsAt, now: context.date))
                }
            }
        }
        .frame(height: 14)
    }

    /// "2h 14m"
    static func shortReset(_ date: Date?, now: Date) -> String? {
        guard let date, date > now else { return nil }
        let minutes = Int(date.timeIntervalSince(now) / 60)
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }

    /// "Sat 9 AM"
    static func dayReset(_ date: Date?, now: Date) -> String? {
        guard let date, date > now else { return nil }
        return date.formatted(.dateTime.weekday(.abbreviated).hour())
    }
}

// MARK: - Screenshots

struct ScreenshotsPage: View {
    @ObservedObject var screenshots: ScreenshotService

    var body: some View {
        if screenshots.recent.isEmpty {
            EmptyHint(symbol: "photo.stack", text: "Your recent screenshots show up here")
        } else {
            HStack(spacing: 8) {
                ForEach(screenshots.recent.prefix(4)) { shot in
                    ShotThumbnail(image: screenshots.thumbnails[shot.url], url: shot.url,
                                  onOpen: { screenshots.open(shot) },
                                  onCopy: { screenshots.copy(shot) },
                                  onDelete: { screenshots.moveToTrash(shot) })
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
            .animation(.spring(response: 0.38, dampingFraction: 0.78), value: screenshots.recent.map(\.url))
        }
    }
}

struct ShotThumbnail: View {
    let image: NSImage?
    let url: URL
    let onOpen: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false
    @State private var copied = false

    /// Debug aid (`GLASSNOTCH_SHOW_ACTIONS=1`): show the corner buttons without hovering.
    private static let alwaysShowActions = ProcessInfo.processInfo.environment["GLASSNOTCH_SHOW_ACTIONS"] != nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: onOpen) {
            ZStack {
                shape.fill(Color.primary.opacity(0.09))
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                }
            }
            .frame(width: 84, height: 56)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(hovering ? 0.5 : 0.12), lineWidth: 1))
            .scaleEffect(hovering ? 1.04 : 1)
        }
        .buttonStyle(.plain)
        // Copy and delete: small glass buttons in the top-right corner, shown on hover.
        .overlay(alignment: .topTrailing) {
            if hovering || copied || Self.alwaysShowActions {
                HStack(spacing: 3) {
                    ThumbnailAction(symbol: copied ? "checkmark" : "doc.on.doc",
                                    tint: copied ? AgentPhase.done.color : .white,
                                    help: "Copy screenshot") {
                        onCopy()
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.65)) { copied = true }
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(1100))
                            withAnimation(.easeOut(duration: 0.2)) { copied = false }
                        }
                    }
                    ThumbnailAction(symbol: "trash", tint: .white, help: "Move to Trash", action: onDelete)
                }
                .padding(4)
                .transition(.scale(scale: 0.5, anchor: .topTrailing).combined(with: .opacity))
            }
        }
        .trackHover($hovering, animation: .spring(response: 0.25, dampingFraction: 0.7))
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .help("Click to open, drag to use it somewhere")
    }
}

/// Tiny round glass button used on screenshot thumbnails.
private struct ThumbnailAction: View {
    let symbol: String
    let tint: Color
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 19, height: 19)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .liquidGlass(in: Circle(), interactive: true, darken: 0.35)
        .help(help)
    }
}
