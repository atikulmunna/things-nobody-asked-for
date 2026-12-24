import SwiftUI

struct Arc: Equatable {
    var phase: Phase
    var progress: Double = 1
}

extension Run {
    /// One arc per job, so a ring shows how many jobs there are, how far each has got and which one broke.
    /// Past a dozen jobs the arcs get too short to read, and the ring becomes a single one.
    var arcs: [Arc] {
        let shown = jobs.filter { $0.phase != .skipped }
        if shown.isEmpty { return [Arc(phase: phase, progress: phase.isActive ? 0 : 1)] }
        if shown.count <= 12 { return shown.map { Arc(phase: $0.phase, progress: $0.phase == .failed ? 1 : $0.progress) } }
        return [Arc(phase: phase, progress: phase.isActive ? shown.reduce(0) { $0 + $1.progress } / Double(shown.count) : 1)]
    }
}

/// The app's one status mark, used at every size: in lists, beside pins and in page headers.
struct Ring: View {
    let arcs: [Arc]
    var size: CGFloat = 28
    /// Off when something else sits in the middle.
    var showsSymbol = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ arcs: [Arc], size: CGFloat = 28, showsSymbol: Bool = true) { self.arcs = arcs; self.size = size; self.showsSymbol = showsSymbol }
    init(_ phase: Phase?, size: CGFloat = 28) {
        self.init(phase.map { [Arc(phase: $0, progress: $0 == .running ? 0.35 : $0 == .waiting ? 0 : 1)] } ?? [], size: size)
    }

    private var width: CGFloat { max(1.8, size * 0.1) }
    private var overall: Phase? {
        let phases = arcs.map(\.phase)
        return phases.first { $0 == .running } ?? phases.first { $0 == .failed } ?? phases.first { $0 == .waiting } ?? phases.first
    }

    var body: some View {
        ZStack {
            if arcs.isEmpty { Circle().stroke(track, lineWidth: width) }
            ForEach(arcs.indices, id: \.self) { i in
                let arc = arcs[i], span = span(i)
                Circle().trim(from: span.lowerBound, to: span.upperBound).stroke(track, style: stroke)
                Circle().trim(from: span.lowerBound, to: span.lowerBound + (span.upperBound - span.lowerBound) * arc.progress)
                    .stroke(color(arc.phase), style: stroke)
                    .opacity(arc.progress > 0 ? 1 : 0)
            }
            .rotationEffect(.degrees(-90))
            // Too small for a symbol, but failure shouldn't rest on color alone.
            if size < 20, overall == .failed { Circle().fill(Palette.red).frame(width: size * 0.3, height: size * 0.3) }
            if showsSymbol, size >= 20, let symbol {
                Image(systemName: symbol).font(.system(size: size * 0.34, weight: .medium))
                    .foregroundStyle(overall == .failed ? Palette.red : Palette.mist)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .padding(width / 2)
        .frame(width: size, height: size)
        .animation(reduceMotion ? nil : .smooth(duration: 0.8), value: arcs)
        .accessibilityElement()
        .accessibilityLabel(overall?.spoken ?? "No runs")
    }

    private var stroke: StrokeStyle { StrokeStyle(lineWidth: width, lineCap: arcs.count > 1 ? .butt : .round) }
    private func span(_ i: Int) -> ClosedRange<Double> {
        guard arcs.count > 1 else { return 0...1 }
        let slot = 1 / Double(arcs.count), gap = min(0.022, slot * 0.3)
        return (Double(i) * slot + gap / 2)...(Double(i + 1) * slot - gap / 2)
    }
    private var track: Color { Palette.track }
    private func color(_ phase: Phase) -> Color {
        switch phase {
        case .running, .waiting: Palette.aqua
        case .passed: Palette.green
        case .failed: Palette.red
        case .skipped, .cancelled, .blocked: Palette.lichen.opacity(0.5)
        }
    }
    private var symbol: String? {
        switch overall {
        case .passed: "checkmark"
        case .failed: "exclamationmark"
        case .cancelled, .skipped: "minus"
        case .blocked: "hand.raised"
        default: nil
        }
    }
}

extension Phase {
    var spoken: String {
        switch self {
        case .waiting: "Queued"
        case .running: "Running"
        case .passed: "Passed"
        case .failed: "Failed"
        case .skipped: "Skipped"
        case .cancelled: "Cancelled"
        case .blocked: "Needs approval"
        }
    }
}
