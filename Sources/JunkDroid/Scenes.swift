import JunkDroidCore
import SwiftUI

/// While scanning: the droid sweeps the light of its eyes over names as they go by.
struct ScanningView: View {
    var model: AppModel

    var body: some View {
        // The name sits in the lower part of the light, which sweeps across it.
        VStack(spacing: 92) {
            DroidView(mood: .scanning, since: model.phaseSince, beams: true).frame(height: 150)
            Text(model.scanningName.isEmpty ? " " : model.scanningName)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 320)
        }
    }
}

/// The show: files fly into the droid, the counter climbs, and it celebrates.
struct CleaningScene: View {
    var model: AppModel

    private var failures: [Cleaner.Failure] { model.phase == .done ? model.outcome?.failed ?? [] : [] }
    private var movedNothing: Bool { model.phase == .done && model.outcome?.moved.isEmpty != false && model.outcome?.cleared == nil }

    private var mood: DroidView.Mood {
        switch model.phase {
        case .done: movedNothing ? .sorry : .happy
        default: .eating
        }
    }

    var body: some View {
        ZStack {
            GeometryReader { proxy in
                let droid = CGRect(x: proxy.size.width / 2 - 88, y: proxy.size.height * 0.46 - 100, width: 175, height: 200)
                DroidView(mood: mood, since: model.phaseSince, gulp: model.gulp)
                    .frame(width: droid.width, height: droid.height)
                    .position(x: droid.midX, y: droid.midY)
                FlightLayer(flights: model.flights, size: proxy.size,
                            mouth: CGPoint(x: droid.midX, y: droid.minY + droid.height * DroidArt.mouth.y / DroidArt.box.height))
                VStack(spacing: 8) { caption }
                    // The old caption leaves at once, so the two never overlap.
                    .id(model.phase)
                    .transition(.asymmetric(insertion: .scale(scale: 0.9).combined(with: .opacity), removal: .identity))
                    .frame(width: max(0, proxy.size.width - 80))
                    .position(x: droid.midX, y: droid.maxY + (proxy.size.height - droid.maxY) / 2)
            }
            if model.phase == .done, !movedNothing { Confetti(since: model.phaseSince) }
        }
    }

    @ViewBuilder private var caption: some View {
        switch model.phase {
        case .done:
            if let cleared = model.outcome?.cleared {
                Text("\(cleared.fileSize) cleared").font(.system(size: 22, weight: .bold))
                Text("\(model.engine.rawValue) can take a moment to hand the space back to macOS.").font(.system(size: 12)).foregroundStyle(.secondary)
            } else if let problem = model.outcome?.problem {
                Text("\(model.engine.rawValue) didn't finish").font(.system(size: 20, weight: .bold))
                Text(problem).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            } else if let outcome = model.outcome, !outcome.moved.isEmpty {
                Text("\(outcome.bytes.fileSize) in the Trash").font(.system(size: 22, weight: .bold))
                Text("Empty the Trash to free the space.").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                Text(failures.isEmpty ? "Nothing was moved" : "I couldn't move that").font(.system(size: 20, weight: .bold))
            }
            failureList
            HStack(spacing: 10) {
                if model.outcome?.moved.isEmpty == false {
                    Button("Undo") { model.undo() }.keyboardShortcut("z")
                    Button("Open Trash") { model.openTrash() }
                }
                Button { model.dismissOutcome() } label: { MainButtonLabel(text: "Done") }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .padding(.top, 6)
        case .undoing:
            Text("Putting it all back…").font(.system(size: 20, weight: .bold))
        default:
            if model.page == .docker {
                Text("Clearing the build cache…").font(.system(size: 20, weight: .bold))
            } else {
                Text(model.swallowed.fileSize)
                    .font(.system(size: 30, weight: .bold)).monospacedDigit()
                    .contentTransition(.numericText(value: Double(model.swallowed)))
            }
            Text("Nom nom nom").font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var failureList: some View {
        if !failures.isEmpty {
            VStack(spacing: 3) {
                ForEach(failures.prefix(3)) { failure in
                    Text("\(failure.url.lastPathComponent): \(failure.reason)").lineLimit(1).truncationMode(.middle)
                }
                if failures.count > 3 { Text("and \(failures.count - 3) more") }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
            if failures.contains(where: { $0.isPermission && $0.url.pathExtension == "app" }) {
                Text("Allow JunkDroid under App Management, or drag the app to the Trash in Finder and scan again.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Open App Management Settings…") { model.openPrivacySettings("Privacy_AppBundles") }.controlSize(.small)
            }
        }
    }
}

/// Items in the air, each on its own arc into (or out of) the droid.
private struct FlightLayer: View {
    var flights: [Flight]
    var size: CGSize
    var mouth: CGPoint
    @Environment(\.theme) private var theme

    var body: some View {
        TimelineView(.animation(paused: flights.isEmpty)) { timeline in
            ZStack {
                ForEach(flights) { flight in
                    let progress = min(1, max(0, timeline.date.timeIntervalSince(flight.start) / Flight.duration))
                    let along = flight.outward ? 1 - progress : progress
                    tile(flight)
                        .scaleEffect(1 - 0.72 * along * along)
                        .rotationEffect(.degrees((flight.seed.truncatingRemainder(dividingBy: 2) == 0 ? 1 : -1) * 200 * along))
                        .opacity(min(1, min(along * 6, (1 - along) * 8)))
                        .position(point(flight, along))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func tile(_ flight: Flight) -> some View {
        Group {
            if let icon = flight.icon {
                Image(nsImage: icon).resizable()
            } else {
                Image(systemName: flight.symbol).font(.system(size: 20, weight: .semibold)).foregroundStyle(.black.opacity(0.8))
                    .frame(width: 42, height: 42)
                    .background(theme.accent.gradient, in: .rect(cornerRadius: 11, style: .continuous))
            }
        }
        .frame(width: 46, height: 46)
    }

    /// A curve from somewhere along the sides, up over the droid, and down into its mouth.
    private func point(_ flight: Flight, _ along: Double) -> CGPoint {
        var random = SeededRandom(seed: UInt64(flight.seed) &+ 11)
        let side: Double = flight.seed.truncatingRemainder(dividingBy: 2) == 0 ? -1 : 1
        let start = CGPoint(x: size.width / 2 + side * size.width * random.next(in: 0.34...0.5), y: size.height * random.next(in: 0.2...0.8))
        let peak = CGPoint(x: mouth.x + side * random.next(in: 20...90), y: mouth.y - random.next(in: 110...170))
        // Slow to leave, fast to land.
        let t = along * along * (1.6 - 0.6 * along)
        let a = (1 - t) * (1 - t), b = 2 * (1 - t) * t, c = t * t
        return CGPoint(x: a * start.x + b * peak.x + c * mouth.x, y: a * start.y + b * peak.y + c * mouth.y)
    }
}
