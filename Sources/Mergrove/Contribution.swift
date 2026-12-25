import SwiftUI

/// What you did in one repository since your first commit there.
struct Contribution: Equatable, Sendable {
    struct Week: Equatable, Sendable {
        let start: Date
        var commits = 0, added = 0, removed = 0
        /// How many weeks were put together here.
        var span = 1
    }
    /// Your commits on the main branch, without merges.
    struct Work: Equatable, Sendable {
        /// Without gaps, from your first week to the latest one.
        let weeks: [Week]
        /// Everybody's commits, yours included.
        let everyone: Int
        var commits: Int { weeks.reduce(0) { $0 + $1.commits } }
        var added: Int { weeks.reduce(0) { $0 + $1.added } }
        var removed: Int { weeks.reduce(0) { $0 + $1.removed } }
        /// "40%", and "under 1%" instead of nothing at all.
        var share: String { Self.share(commits, of: everyone) }
        static func share(_ part: Int, of all: Int) -> String { part * 100 < all ? "under 1%" : "\(Int((Double(part) / Double(max(all, 1)) * 100).rounded()))%" }

        /// No more than fit side by side: a long time is put together from several weeks each. A short one starts further back, so that its bars don't look lost.
        func columns(_ most: Int = 52, least: Int = 26) -> [Week] {
            guard let first = weeks.first else { return [] }
            let size = (weeks.count + most - 1) / most
            // The latest column is a whole one, the first may not be.
            let spare = weeks.count % size, starts = (spare > 0 ? [0] : []) + Array(stride(from: spare, to: weeks.count, by: size))
            let found = starts.enumerated().map { i, start in
                weeks[start..<(i + 1 < starts.count ? starts[i + 1] : weeks.count)].dropFirst().reduce(into: weeks[start]) { $0.commits += $1.commits; $0.added += $1.added; $0.removed += $1.removed; $0.span += 1 }
            }
            return (0..<max(0, least - found.count)).reversed().map { Week(start: first.start - Double($0 + 1) * 604_800) } + found
        }
        /// The last 52 weeks, two to a column, so that rows below each other show the same time.
        func lastYear(_ now: Date = .now) -> [Week] {
            guard let latest = weeks.last else { return [] }
            let since = max(0, Int(now.timeIntervalSince(latest.start) / 604_800))
            let all = (weeks + (0..<since).map { Week(start: latest.start + Double($0 + 1) * 604_800) }).suffix(52), first = all.first ?? latest
            return Work(weeks: (0..<52 - all.count).reversed().map { Week(start: first.start - Double($0 + 1) * 604_800) } + all, everyone: everyone).columns(26)
        }
    }
    var pulls = 0, merged = 0
    var work: Work?
    /// GitHub works the numbers out when somebody asks, which can take it a moment. This is how often it said so.
    var waits = 0
    var isCounting: Bool { waits > 0 }
    /// Seconds until asking again: soon at first, then less and less often.
    var pause: Double? { isCounting ? min(Double(waits) * 4, 60) : nil }
}

extension API {
    struct Contributor: Decodable, Sendable {
        struct Week: Decodable, Sendable { let w: Int, a: Int, d: Int, c: Int }
        let author: Actor?, total: Int, weeks: [Week]
    }
    struct PartAnswer: Decodable, Sendable {
        struct Viewer: Decodable, Sendable { let login: String }
        struct Count: Decodable, Sendable { let issueCount: Int }
        let viewer: Viewer, pulls: Count, merged: Count
    }
    static let part = "query($p:String!,$m:String!){viewer{login} pulls:search(query:$p,type:ISSUE,first:1){issueCount} merged:search(query:$m,type:ISSUE,first:1){issueCount}}"

    static func work(_ all: [Contributor], of login: String) -> Contribution.Work? {
        guard let you = all.first(where: { $0.author?.login == login }) else {
            // GitHub lists a hundred people at most, so in a longer list you may just be further down.
            return all.count < 100 ? Contribution.Work(weeks: [], everyone: all.reduce(0) { $0 + $1.total }) : nil
        }
        // A week begins at midnight in Greenwich. Midday is on the same day almost everywhere.
        let weeks = you.weeks.sorted { $0.w < $1.w }.drop { $0.c == 0 }.map { Contribution.Week(start: Date(timeIntervalSince1970: Double($0.w) + 43_200), commits: $0.c, added: $0.a, removed: $0.d) }
        return Contribution.Work(weeks: Array(weeks), everyone: all.reduce(0) { $0 + $1.total })
    }
}

extension GitHubClient {
    nonisolated func contribution(_ repo: String, after last: Contribution? = nil) async throws -> Contribution {
        async let asked: API.PartAnswer = query(API.part, ["p": "repo:\(repo) is:pr author:@me", "m": "repo:\(repo) is:pr is:merged author:@me"])
        async let people: [API.Contributor]? = getWhenReady("repos/\(repo)/stats/contributors")
        let (counts, all) = try await (asked, people)
        return Contribution(pulls: counts.pulls.issueCount, merged: counts.merged.issueCount, work: all.flatMap { API.work($0, of: counts.viewer.login) }, waits: all == nil ? (last?.waits ?? 0) + 1 : 0)
    }
}

/// Weeks side by side, with added lines going up and removed ones down.
struct WeekBars: View {
    let columns: [Contribution.Week], step: Double, bar: Double, height: Double
    var pointed: Contribution.Week?
    var body: some View {
        let width = Double(columns.count) * step - (step - bar)
        Canvas { context, _ in
            // Cube roots, or one big week would flatten all the others.
            let up = columns.map { cbrt(Double(max($0.added, 0))) }, down = columns.map { cbrt(Double(max($0.removed, 0))) }
            let highest = up.max() ?? 0, lowest = down.max() ?? 0, scale = (height - 1) / max(highest + lowest, 1)
            let middle = highest + lowest > 0 ? highest * scale : (height - 1) / 2
            context.fill(Path(CGRect(x: 0, y: middle, width: width, height: 1)), with: .color(Palette.track))
            for (i, week) in columns.enumerated() {
                let x = Double(i) * step, faded = pointed != nil && pointed != week
                // A week with commits is never invisible.
                if week.added > 0 { context.fill(Path(CGRect(x: x, y: middle - max(1, up[i] * scale), width: bar, height: max(1, up[i] * scale))), with: .color(Palette.green.opacity(faded ? 0.4 : 1))) }
                if week.removed > 0 { context.fill(Path(CGRect(x: x, y: middle + 1, width: bar, height: max(1, down[i] * scale))), with: .color(Palette.red.opacity(faded ? 0.4 : 1))) }
            }
        }
        .frame(width: width, height: height)
    }
}

/// Your part on a row of the Shared list, in columns that line up from row to row.
struct ContributionCells: View {
    let part: Contribution
    /// Whether there is room for the bars.
    var roomy = true
    static func width(roomy: Bool) -> Double { 104 + 14 + 76 + (roomy ? 77 + 18 : 0) }

    var body: some View {
        let commits = part.work?.commits ?? 0, lines = (part.work?.added ?? 0) + (part.work?.removed ?? 0)
        HStack(spacing: 0) {
            if roomy {
                Group { if let work = part.work, lines > 0 { WeekBars(columns: work.lastYear(), step: 3, bar: 2, height: 26) } else { Color.clear } }
                    .frame(width: 77, height: 26).padding(.trailing, 18).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                if part.isCounting { Text("Counting…") }
                else if commits > 0 { count(commits, "commit") }
                else if part.work != nil, part.pulls == 0 { Text("No commits") }
                if part.pulls > 0 { count(part.pulls, "pull request") }
            }
            .frame(width: 104, alignment: .leading)
            VStack(alignment: .trailing, spacing: 3) {
                if let work = part.work, lines > 0 {
                    Text("+\(work.added.formatted())").foregroundStyle(Palette.green)
                    Text("−\(work.removed.formatted())").foregroundStyle(Palette.red)
                }
            }
            .minimumScaleFactor(0.8).frame(width: 76, alignment: .trailing).padding(.leading, 14)
        }
        .font(.small).monospacedDigit().foregroundStyle(Palette.lichen).lineLimit(1)
    }
    private func count(_ number: Int, _ name: String) -> Text { Text("\(Text(number.formatted()).foregroundStyle(Palette.mist)) \(name)\(number == 1 ? "" : "s")") }
}

/// Your part in somebody else's repository: a few numbers, and your weeks with added lines going up and removed ones down.
struct ContributionView: View {
    @State var pointed: Contribution.Week?
    let part: Contribution
    static let height = 46.0
    private static let step = 5.5, bar = 4.0, chart = 30.0

    var body: some View {
        Group {
            if let work = part.work, work.commits > 0 {
                // With less room each bar stands for more weeks, and before a number gets cut off the bars go.
                ViewThatFits(in: .horizontal) { row(work, work.columns()); row(work, work.columns(26)); row(work, []) }
            } else {
                HStack(alignment: .bottom, spacing: 30) {
                    if part.isCounting { figure("…", "commits, GitHub is still counting") }
                    else if part.work != nil { figure("0", "commits of yours so far") }
                    else { figure("–", "commits, GitHub names only the top 100 people") }
                    if part.pulls > 0 { pulls }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func row(_ work: Contribution.Work, _ columns: [Contribution.Week]) -> some View {
        HStack(alignment: .bottom, spacing: 30) {
            figure(work.commits.formatted(), "\(work.commits == 1 ? "commit" : "commits"), \(work.share) of all")
            if part.pulls > 0 { pulls }
            // In very large repositories GitHub doesn't count lines.
            if work.added + work.removed > 0 {
                figure("+\(work.added.formatted())", "lines added", Palette.green)
                figure("−\(work.removed.formatted())", "lines removed", Palette.red)
            }
            Spacer(minLength: Self.spare(columns.count))
            if !columns.isEmpty, work.added + work.removed > 0 { weeks(columns) }
        }
    }
    private var pulls: some View {
        figure(part.pulls.formatted(), "\(part.pulls == 1 ? "pull request" : "pull requests")\(part.merged == 0 ? "" : part.merged == part.pulls ? (part.pulls == 1 ? ", merged" : ", all merged") : ", \(part.merged.formatted()) merged")")
    }
    private func figure(_ number: String, _ label: String, _ color: Color = Palette.mist) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(number).font(.system(size: 17, weight: .medium)).monospacedDigit().foregroundStyle(color)
            Text(label).font(.system(size: 11)).foregroundStyle(Palette.lichen)
        }
        .lineLimit(1).fixedSize().accessibilityElement(children: .combine)
    }

    private static func width(_ columns: Int) -> Double { Double(columns) * step - (step - bar) }
    /// What a few bars leave free to their left, because the line about one week is longer than they are wide.
    private static func spare(_ columns: Int) -> Double { columns == 0 ? 0 : max(0, 195 - width(columns)) }

    private func weeks(_ columns: [Contribution.Week]) -> some View {
        // The gap between two figures is free as well.
        let width = Self.width(columns.count), room = Self.spare(columns.count) + 50
        return VStack(alignment: .leading, spacing: 3) {
            WeekBars(columns: columns, step: Self.step, bar: Self.bar, height: Self.chart, pointed: pointed)
            .contentShape(.rect)
            .onContinuousHover { phase in
                if case .active(let at) = phase { pointed = Self.week(at: at.x, in: columns) } else { pointed = nil }
            }
            Group {
                if let pointed {
                    ViewThatFits(in: .horizontal) { Text(Self.line(pointed)); Text(Self.line(pointed, short: true)) }
                        .frame(width: width + room, alignment: .trailing).padding(.leading, -room)
                } else {
                    // Below your first week, as far as the text fits there.
                    HStack(spacing: 0) {
                        Spacer(minLength: 0).frame(maxWidth: Double(columns.firstIndex { $0.commits > 0 } ?? 0) * Self.step).layoutPriority(1)
                        Text(since).fixedSize().layoutPriority(2)
                        Spacer(minLength: 0)
                    }
                    .frame(width: width)
                }
            }
            .font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.lichen).lineLimit(1)
        }
        .accessibilityElement().accessibilityLabel("Your weeks").accessibilityValue(since)
    }
    static func week(at x: Double, in columns: [Contribution.Week]) -> Contribution.Week? {
        x >= 0 && Int(x / step) < columns.count ? columns[Int(x / step)] : nil
    }
    private var since: String { (part.work?.weeks.first?.start).map { "Since \(Self.day($0))" } ?? "" }
    static func line(_ week: Contribution.Week, short: Bool = false) -> String {
        let when = week.span == 1 ? "Week of \(day(week.start))" : "\(week.span) weeks from \(day(week.start))"
        guard week.commits > 0 else { return "\(when): nothing" }
        return "\(when): \(short ? "" : "\(week.commits.formatted()) \(week.commits == 1 ? "commit" : "commits"), ")+\(week.added.formatted()) −\(week.removed.formatted())"
    }
    /// The year only where it isn't this one.
    static func day(_ date: Date) -> String {
        let day = Date.FormatStyle.dateTime.day().month(.abbreviated)
        return date.formatted(Calendar.current.isDate(date, equalTo: .now, toGranularity: .year) ? day : day.year())
    }
}
