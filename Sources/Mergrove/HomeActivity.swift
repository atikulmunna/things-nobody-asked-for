import SwiftUI

/// Something you did, in the same shape as the rows around it.
struct DeedRow: View {
    @Environment(Store.self) private var store
    let deed: Deed
    var body: some View {
        Row(height: 52) { store.open(deed.route) } content: {
            glyph.foregroundStyle(Palette.lichen).frame(width: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(deed.text).foregroundStyle(Palette.mist).lineLimit(1)
                Text(deed.repo.repoName).font(.small).foregroundStyle(Palette.lichen).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(Format.ago(deed.date)).font(.small).foregroundStyle(Palette.lichen).fixedSize()
        }
    }
    @ViewBuilder private var glyph: some View {
        switch deed.kind {
        case .push: CommitGlyph()
        case .pull: PullRequestGlyph()
        case .merge: MergeGlyph()
        case .release: Image(systemName: "tag").font(.system(size: 12, weight: .medium))
        case .issue: Image(systemName: "smallcircle.filled.circle")
        case .comment: Image(systemName: "bubble.left").font(.system(size: 12))
        case .start: Image(systemName: "book.closed").font(.system(size: 12))
        }
    }
}

/// How the year fills the window, whatever its width: side by side with smaller squares if need be, or below each other with larger ones.
struct YearLayout: Equatable {
    static let places = 200.0, gap = 3.0
    var isRow = true
    /// From one week to the next, and the longest bar of a weekday.
    var step = 14.0, bar = 70.0

    init(room: Double, weeks: Int) {
        let count = Double(max(weeks, 1))
        // Next to the graph: the names and bars of the weekdays, the most used repositories, and the space between them.
        func step(_ bar: Double) -> Double { ((room + Self.gap - 14 - 33 - bar - 32 - Self.places) / count * 2).rounded(.down) / 2 }
        if step(70) >= 14 { return }
        if step(50) >= 12 { self.step = min(step(50), 14); bar = 50 } else { isRow = false; self.step = max((room + Self.gap) / count, 6) }
    }
}

/// When you worked in the last twelve months, on which days of the week, and on what.
struct YearView: View {
    @Environment(Store.self) private var store
    @State private var pointed: Year.Day?
    @State private var room = 1_100.0
    let year: Year
    private static let top = 20.0
    private var layout: YearLayout { YearLayout(room: room, weeks: year.weeks.count) }
    private var bar: Color { Palette.lichen.opacity(0.75) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Your year").font(.heading).foregroundStyle(Palette.mist)
                Text(line).font(.small).foregroundStyle(Palette.lichen).monospacedDigit().lineLimit(1)
            }
            let layout = layout
            if layout.isRow {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 14) { HStack(alignment: .bottom, spacing: 14) { graph(layout.step); weekdays(layout.step, layout.bar) }; facts }.layoutPriority(1)
                    Spacer(minLength: 32)
                    places.frame(minWidth: YearLayout.places, maxWidth: 250)
                }
            } else {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 14) { graph(layout.step); facts }
                    HStack(alignment: .top, spacing: 48) { VStack(alignment: .leading, spacing: 7) { caption("By weekday"); weekdays(14, layout.bar) }; places }
                }
            }
        }
        // As wide as the window allows, even while what is inside is still wider.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { room = $0 }
        .padding(.horizontal, 12)
    }

    /// The whole year, or the day under the pointer.
    private var line: String {
        if let pointed {
            let day = pointed.date.formatted(.dateTime.weekday(.wide).day().month(.wide))
            return "\(pointed.count == 0 ? "Nothing" : pointed.count.formatted()) on \(day)"
        }
        return "\(year.total.formatted()) contribution\(year.total == 1 ? "" : "s") on \(year.activeDays) day\(year.activeDays == 1 ? "" : "s")"
    }
    private var facts: some View {
        HStack(spacing: 26) {
            fact(year.lastWeeks, "in the last 4 weeks, \(year.weeksBefore.formatted()) in the 4 before")
            if let best = year.busiest { fact(best.count, "on your busiest day, \(best.date.formatted(.dateTime.day().month(.wide)))") }
        }
    }
    private func fact(_ number: Int, _ text: String) -> some View {
        HStack(spacing: 5) { Text(number.formatted()).font(.strong13).foregroundStyle(Palette.mist); Text(text).font(.small).foregroundStyle(Palette.lichen) }
            .lineLimit(1).accessibilityElement(children: .combine)
    }

    /// Drawn in one piece, because it would be almost four hundred views.
    private func graph(_ step: Double) -> some View {
        // On whole pixels, or the squares get soft edges.
        func edge(_ n: Int) -> Double { (Double(n) * step * 2).rounded() / 2 }
        let cell = ((step - YearLayout.gap) * 2).rounded(.down) / 2
        return Canvas { context, _ in
            for (x, week) in year.weeks.enumerated() {
                // A month's name stands above the week it begins in, if there is room for it before the end.
                if x < year.weeks.count - 2, let first = week.first(where: { Calendar.current.component(.day, from: $0.date) == 1 }) {
                    context.draw(Text(first.date.formatted(.dateTime.month(.abbreviated))).font(.system(size: 11)).foregroundStyle(Palette.lichen), at: CGPoint(x: edge(x), y: 0), anchor: .topLeading)
                }
                for day in week {
                    let shape = RoundedRectangle(cornerRadius: 2.5).path(in: CGRect(x: edge(x), y: Self.top + edge(day.weekday), width: cell, height: cell))
                    context.fill(shape, with: .color(Palette.shades[day.level]))
                    if day == pointed { context.stroke(shape, with: .color(Palette.mist), lineWidth: 1) }
                }
            }
        }
        .frame(width: Double(year.weeks.count) * step - YearLayout.gap, height: Self.top + 7 * step - YearLayout.gap)
        .contentShape(.rect)
        .onContinuousHover { phase in
            if case .active(let at) = phase { pointed = day(at: at) } else { pointed = nil }
        }
        .accessibilityElement().accessibilityLabel("Contributions per day").accessibilityValue(line)
    }
    private func caption(_ text: String) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(Palette.lichen) }
    func day(at point: CGPoint) -> Year.Day? {
        let step = layout.step, x = Int(point.x / step), y = Int((point.y - Self.top) / step)
        guard point.x >= 0, point.y >= Self.top, year.weeks.indices.contains(x) else { return nil }
        return year.weeks[x].first { $0.weekday == y }
    }
    /// One bar for each row of the graph.
    private func weekdays(_ step: Double, _ longest: Double) -> some View {
        let most = Double(max(year.weekdays.max() ?? 1, 1)), names = Calendar.current.shortWeekdaySymbols
        return VStack(alignment: .leading, spacing: YearLayout.gap) {
            ForEach(0..<7, id: \.self) { day in
                HStack(spacing: 8) {
                    Text(names[day]).font(.system(size: 11)).foregroundStyle(Palette.lichen).frame(width: 25, alignment: .leading)
                    RoundedRectangle(cornerRadius: 2).fill(bar).frame(width: longest * Double(year.weekdays[day]) / most, height: 5).frame(width: longest, alignment: .leading)
                }
                .frame(height: step - YearLayout.gap).help("\(year.weekdays[day].formatted()) in the year")
                .accessibilityElement().accessibilityLabel(names[day]).accessibilityValue(year.weekdays[day].formatted())
            }
        }
    }
    @ViewBuilder private var places: some View {
        if !year.places.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                caption("Most commits").padding(.bottom, 4)
                ForEach(year.places, id: \.repo) { PlaceRow(place: $0, share: Double($0.commits) / Double(max(year.places[0].commits, 1)), bar: bar) }
            }
        }
    }
}

private struct PlaceRow: View {
    @Environment(Store.self) private var store
    @State private var hovering = false
    let place: Year.Place, share: Double, bar: Color
    var body: some View {
        Button { store.open(.repo(place.repo)) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Text(place.repo.repoName).foregroundStyle(Palette.mist).lineLimit(1).truncationMode(.middle)
                    if place.isPrivate { Image(systemName: "lock.fill").font(.system(size: 8.5)).foregroundStyle(Palette.lichen).accessibilityLabel("Private") }
                    Spacer(minLength: 8)
                    Text(place.commits.formatted()).monospacedDigit().foregroundStyle(hovering ? Palette.mist : Palette.lichen)
                }
                .font(.small)
                Capsule().fill(hovering ? Palette.mist : bar).frame(height: 3).scaleEffect(x: share, anchor: .leading)
            }
            .padding(.vertical, 4.5).contentShape(.rect)
        }
        .buttonStyle(Press()).onHover { hovering = $0 }.animation(.easeOut(duration: 0.12), value: hovering).help(place.repo)
    }
}
