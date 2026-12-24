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

/// When you worked in the last twelve months, on which days of the week, and on what.
struct YearView: View {
    @Environment(Store.self) private var store
    @State private var pointed: Year.Day?
    let year: Year
    private static let cell = 11.0, step = 14.0, top = 20.0
    private var bar: Color { Palette.lichen.opacity(0.75) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Your year").font(.heading).foregroundStyle(Palette.mist)
                Text(line).font(.small).foregroundStyle(Palette.lichen).monospacedDigit().lineLimit(1)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 14) { HStack(alignment: .bottom, spacing: 14) { graph; weekdays }; facts }
                    Spacer(minLength: 32)
                    places.frame(minWidth: 200, idealWidth: 200, maxWidth: 250)
                }
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 14) { graph; facts }
                    HStack(alignment: .top, spacing: 48) { VStack(alignment: .leading, spacing: 7) { caption("By weekday"); weekdays }; places }.frame(width: width)
                }
            }
        }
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
    private var graph: some View {
        Canvas { context, _ in
            for (x, week) in year.weeks.enumerated() {
                // A month's name stands above the week it begins in, if there is room for it before the end.
                if x < year.weeks.count - 2, let first = week.first(where: { Calendar.current.component(.day, from: $0.date) == 1 }) {
                    context.draw(Text(first.date.formatted(.dateTime.month(.abbreviated))).font(.system(size: 11)).foregroundStyle(Palette.lichen), at: CGPoint(x: Double(x) * Self.step, y: 0), anchor: .topLeading)
                }
                for day in week {
                    let shape = RoundedRectangle(cornerRadius: 2.5).path(in: CGRect(x: Double(x) * Self.step, y: Self.top + Double(day.weekday) * Self.step, width: Self.cell, height: Self.cell))
                    context.fill(shape, with: .color(Palette.shades[day.level]))
                    if day == pointed { context.stroke(shape, with: .color(Palette.mist), lineWidth: 1) }
                }
            }
        }
        .frame(width: width, height: Self.top + 7 * Self.step - (Self.step - Self.cell))
        .contentShape(.rect)
        .onContinuousHover { phase in
            if case .active(let at) = phase { pointed = day(at: at) } else { pointed = nil }
        }
        .accessibilityElement().accessibilityLabel("Contributions per day").accessibilityValue(line)
    }
    private var width: Double { Double(year.weeks.count) * Self.step - (Self.step - Self.cell) }
    private func caption(_ text: String) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(Palette.lichen) }
    func day(at point: CGPoint) -> Year.Day? {
        let x = Int(point.x / Self.step), y = Int((point.y - Self.top) / Self.step)
        guard point.x >= 0, point.y >= Self.top, year.weeks.indices.contains(x) else { return nil }
        return year.weeks[x].first { $0.weekday == y }
    }
    /// One bar for each row of the graph.
    private var weekdays: some View {
        let most = Double(max(year.weekdays.max() ?? 1, 1)), names = Calendar.current.shortWeekdaySymbols
        return VStack(alignment: .leading, spacing: Self.step - Self.cell) {
            ForEach(0..<7, id: \.self) { day in
                HStack(spacing: 8) {
                    Text(names[day]).font(.system(size: 11)).foregroundStyle(Palette.lichen).frame(width: 25, alignment: .leading)
                    RoundedRectangle(cornerRadius: 2).fill(bar).frame(width: 70 * Double(year.weekdays[day]) / most, height: 5).frame(width: 70, alignment: .leading)
                }
                .frame(height: Self.cell).help("\(year.weekdays[day].formatted()) in the year")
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
