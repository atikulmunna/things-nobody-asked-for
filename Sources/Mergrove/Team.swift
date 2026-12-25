import SwiftUI

/// How far back the graphs of a repository go.
enum Span: String, CaseIterable, Sendable {
    case month = "Month", quarter = "3 months", half = "6 months", year = "Year", all = "All"
    /// The week that is going on counts as well. Nil goes back to the first commit.
    var weeks: Int? { switch self { case .month: 5; case .quarter: 14; case .half: 27; case .year: 53; case .all: nil } }
}

/// What the graphs of a repository count.
enum Measure: CaseIterable, Sendable {
    case commits, added, removed
    var color: Color { switch self { case .commits: Palette.blue; case .added: Palette.green; case .removed: Palette.red } }
    func of(_ week: Contribution.Week) -> Int { switch self { case .commits: week.commits; case .added: week.added; case .removed: week.removed } }
    func number(_ n: Int) -> String { switch self { case .commits: n.formatted(); case .added: "+\(n.formatted())"; case .removed: "−\(n.formatted())" } }
    func name(_ n: Int) -> String { switch self { case .commits: n == 1 ? "commit" : "commits"; case .added: n == 1 ? "line added" : "lines added"; case .removed: n == 1 ? "line removed" : "lines removed" } }
}

/// Everybody's weeks on the main branch of a repository, without merges.
struct Team: Equatable, Sendable {
    typealias Week = Contribution.Week
    struct Member: Identifiable, Equatable, Sendable {
        /// Nil for commits that belong to no account.
        let person: Person?
        /// Only those with commits, oldest first.
        let weeks: [Week]
        var id: String { person?.login ?? "" }
    }
    let members: [Member]
    /// Everybody's together.
    let weeks: [Week]
    /// As in `Contribution`: how often GitHub said that it is still counting.
    var waits = 0
    var isCounting: Bool { waits > 0 }
    var pause: Double? { isCounting ? min(Double(waits) * 4, 60) : nil }
    /// GitHub counts weeks for a hundred people, or some more in very large repositories.
    var isWhole: Bool { members.count < 100 }
    /// There it doesn't count lines.
    var measures: [Measure] { weeks.contains { $0.added + $0.removed > 0 } ? Measure.allCases : [.commits] }

    init(_ members: [Member] = [], waits: Int = 0) {
        self.members = members; self.waits = waits
        var all: [Int: Week] = [:]
        for week in members.lazy.flatMap(\.weeks) { all[Self.number(week.start), default: Week(start: week.start)].add(week) }
        weeks = all.sorted { $0.key < $1.key }.map(\.value)
    }

    /// Weeks since the first Sunday of 1970. GitHub's begin at midnight in Greenwich, ours at midday, which is on the same day almost everywhere.
    static func number(_ date: Date) -> Int { Int(((date.timeIntervalSince1970 - 259_200) / 604_800).rounded(.down)) }
    static func start(_ number: Int) -> Date { Date(timeIntervalSince1970: 259_200 + 43_200 + Double(number) * 604_800) }

    private func first(_ span: Span, _ now: Date) -> Int { span.weeks.map { Self.number(now) - $0 + 1 } ?? min(weeks.first.map { Self.number($0.start) } ?? .max, Self.number(now)) }
    func sum(_ weeks: [Week], _ span: Span, now: Date = .now) -> Week {
        let first = first(span, now)
        return weeks.reduce(into: Week(start: Self.start(first))) { if Self.number($1.start) >= first { $0.add($1) } }
    }
    /// One column for each week, or for several if they wouldn't fit. The latest one is always whole. With too few, more go in front, so that the bars don't look lost.
    func columns(_ weeks: [Week], _ span: Span, most: Int, least: Int = 0, now: Date = .now) -> [Week] {
        let first = first(span, now), last = Self.number(now), size = (last - first + most) / most, count = max((last - first + size) / size, least)
        var all = (0..<count).map { Week(start: Self.start(last + 1 - (count - $0) * size), span: size) }
        // A wrong clock can put a commit into the future.
        for week in weeks { let number = min(Self.number(week.start), last); if number >= first { all[count - 1 - (last - number) / size].add(week) } }
        return all
    }

    /// Somebody on the list, with their weeks if GitHub counted them.
    struct Line: Identifiable, Equatable { let person: Person, weeks: [Week]?, amount: Int; var id: String { person.login } }
    /// Most first. The list of names can go on after those with weeks.
    func lines(_ span: Span, _ measure: Measure, listed: [Contributor] = [], now: Date = .now) -> [Line] {
        let counted = members.compactMap { one in one.person.map { Line(person: $0, weeks: one.weeks, amount: measure.of(sum(one.weeks, span, now: now))) } }, known = Set(counted.map(\.id))
        let others = span == .all && measure == .commits ? listed.filter { !known.contains($0.id) }.map { Line(person: $0.person, weeks: nil, amount: $0.commits) } : []
        return (counted.filter { $0.amount > 0 } + others).sorted { ($0.amount, $1.id.lowercased()) > ($1.amount, $0.id.lowercased()) }
    }
}

extension Contribution.Week {
    mutating func add(_ other: Self) { commits += other.commits; added += other.added; removed += other.removed }
}

extension API {
    static func team(_ all: [Contributor]) -> Team {
        Team(all.sorted { $0.total > $1.total }.map { one in
            Team.Member(person: one.author.map { Person(login: $0.login, avatar: picture($0.avatarUrl)) },
                        weeks: one.weeks.filter { $0.c > 0 }.sorted { $0.w < $1.w }.map { Contribution.Week(start: Date(timeIntervalSince1970: Double($0.w) + 43_200), commits: $0.c, added: $0.a, removed: $0.d) })
        })
    }
}

extension GitHubClient {
    nonisolated func team(_ repo: String, after last: Team? = nil) async throws -> Team {
        let all: [API.Contributor]? = try await getWhenReady("repos/\(repo)/stats/contributors")
        return all.map(API.team) ?? Team(waits: (last?.waits ?? 0) + 1)
    }
    /// Somebody's latest on the main branch.
    nonisolated func commits(_ repo: String, by login: String) async throws -> [Commit] {
        let found: [API.FullCommit] = try await get("repos/\(repo)/commits?author=\(Self.escape(login))&per_page=20")
        return found.map { Commit(id: $0.sha, headline: $0.commit.message.split(separator: "\n").first.map(String.init) ?? "", author: $0.author?.model, name: $0.commit.author.name, date: $0.commit.author.date) }
    }
}

// MARK: Views

/// Asks for everybody's weeks behind what it shows, because GitHub can take a while to count them.
struct WithTeam<Content: View>: View {
    @Environment(Store.self) private var store
    let repo: String
    @ViewBuilder let content: (Team?) -> Content
    @State private var team: Team?
    var body: some View {
        content(team ?? store.kept["team/\(repo)"] as? Team).background {
            Loaded("team/\(repo)", every: \.pause, quiet: true) { try await store.team(repo) } content: { found in
                Color.clear.onChange(of: found, initial: true) { withAnimation(.smooth(duration: 0.25)) { team = found } }
            }
        }
    }
}

/// Weeks of everybody or of one person, with what to count and how far back to go.
struct TeamGraph: View {
    @Environment(Store.self) private var store
    let team: Team?
    /// Whose weeks. Nil shows everybody's.
    var weeks: [Contribution.Week]?
    static let height = 132.0
    @Namespace private var space

    var body: some View {
        @Bindable var store = store
        if let team, !team.isCounting {
            let measures = team.measures, measure = measures.contains(store.measure) ? store.measure : .commits, shown = weeks ?? team.weeks, sum = team.sum(shown, store.span)
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 4) {
                    ForEach(measures, id: \.self) { one in figure(one, one.of(sum), chosen: one == measure && measures.count > 1, of: weeks == nil ? nil : team.sum(team.weeks, store.span).commits) }
                    Spacer(minLength: 12)
                    Tabs(items: Span.allCases.map { ($0, $0.rawValue) }, selection: $store.span)
                }
                // A short history would leave a few bars alone.
                WeekChart(columns: team.columns(shown, store.span, most: 80, least: store.span == .all ? 26 : 0), measure: measure).padding(.horizontal, 12)
            }
        } else {
            VStack(spacing: 10) {
                ProgressView().controlSize(.small)
                if team != nil { Text("GitHub is counting the weeks").font(.small).foregroundStyle(Palette.lichen) }
            }
            // As much room as the graph will take, so that the list stays where it is.
            .frame(maxWidth: .infinity).frame(height: Self.height + 108)
        }
    }

    /// A number that is also the button for its graph.
    private func figure(_ measure: Measure, _ number: Int, chosen: Bool, of all: Int?) -> some View {
        let share = measure == .commits && number > 0 ? all.map { ", \(Contribution.Work.share(number, of: $0)) of all" } ?? "" : ""
        return Button { withAnimation(.snappy(duration: 0.28)) { store.measure = measure } } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(measure.number(number)).font(.system(size: 17, weight: .medium)).monospacedDigit().foregroundStyle(measure == .commits ? Palette.mist : measure.color).contentTransition(.numericText())
                Text(measure.name(number) + share).font(.system(size: 11)).foregroundStyle(Palette.lichen)
            }
            .lineLimit(1).fixedSize().padding(.horizontal, 12).padding(.vertical, 7)
            .background { if chosen { RoundedRectangle(cornerRadius: 10).fill(Palette.raised).matchedGeometryEffect(id: "chosen", in: space) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// A bar for each week, with a scale beside them and the months below.
struct WeekChart: View {
    let columns: [Contribution.Week], measure: Measure
    @State private var pointed: Int?
    @State private var room = 900.0
    private static let scale = 42.0

    var body: some View {
        let values = columns.map(measure.of), marks = Self.marks(values.max() ?? 0), top = Double(marks.last ?? 1), high = TeamGraph.height
        let step = max(1, room - Self.scale) / Double(max(columns.count, 1)), bar = min(max(2, step * 0.74), 36)
        VStack(alignment: .leading, spacing: 8) {
            Text(line).font(.system(size: 11)).monospacedDigit().foregroundStyle(pointed == nil ? Palette.lichen : Palette.mist).lineLimit(1)
            ZStack(alignment: .topLeading) {
                ForEach(marks, id: \.self) { mark in
                    HStack(spacing: 10) {
                        Rectangle().fill(mark == 0 ? Palette.track : Palette.line).frame(height: 1)
                        Text(mark.formatted(.number.notation(.compactName))).font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.lichen).lineLimit(1).frame(width: Self.scale - 10, alignment: .leading)
                    }
                    .frame(height: 14).offset(y: high * (1 - Double(mark) / top) - 7)
                }
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(columns.indices, id: \.self) { i in
                        // A week with something in it is never invisible.
                        UnevenRoundedRectangle(topLeadingRadius: min(3, bar / 3), topTrailingRadius: min(3, bar / 3)).fill(measure.color.opacity(pointed == nil || pointed == i ? 1 : 0.4))
                            .frame(width: bar, height: values[i] == 0 ? 0 : max(2, high * Double(values[i]) / top)).frame(width: step)
                    }
                }
                .frame(height: high, alignment: .bottom).contentShape(.rect)
                .onContinuousHover { phase in
                    if case .active(let at) = phase { pointed = columns.indices.contains(Int(at.x / step)) ? Int(at.x / step) : nil } else { pointed = nil }
                }
                ForEach(Self.dates(columns), id: \.column) { date in
                    // Under the middle of its week, unless it would run into the scale.
                    if Double(date.column) * step < room - Self.scale - 30 {
                        Text(date.text).font(.system(size: 11)).foregroundStyle(Palette.lichen).fixedSize().offset(x: Double(date.column) * step + (step - bar) / 2, y: high + 7)
                    }
                }
            }
            .frame(height: high + 22, alignment: .top)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { room = $0 }
        .accessibilityElement().accessibilityLabel("\(measure.name(0)) by week").accessibilityValue(line)
    }

    /// What a bar is, or the week under the pointer.
    private var line: String {
        guard let pointed, columns.indices.contains(pointed) else {
            guard columns.contains(where: { measure.of($0) > 0 }) else { return "Nothing in this time" }
            let size = columns[0].span
            return "Each bar is \(size == 1 ? "a week" : "\(size) weeks") on the main branch, without merges"
        }
        let week = columns[pointed], n = measure.of(week), when = week.span == 1 ? "Week of \(ContributionView.day(week.start))" : "\(week.span) weeks from \(ContributionView.day(week.start))"
        return "\(when): \(n == 0 ? "nothing" : "\(n.formatted()) \(measure.name(n))")"
    }
    /// Round numbers from zero to at least the highest, no more than five.
    nonisolated static func marks(_ highest: Int) -> [Int] {
        var step = 1, i = 0
        // 1, 2, 5, 10, 20, 50 and so on.
        while highest > step * 4 { step = i % 3 == 1 ? step / 2 * 5 : step * 2; i += 1 }
        return Array(stride(from: 0, through: max(1, (highest + step - 1) / step) * step, by: step))
    }
    /// The first week of a month, of every third month or of a year, whichever leaves enough space between them. For a few weeks, every one of them.
    nonisolated static func dates(_ columns: [Contribution.Week], calendar: Calendar = .current) -> [(column: Int, text: String)] {
        if columns.count < 7 { return columns.enumerated().map { ($0, $1.start.formatted(.dateTime.day().month(.abbreviated))) } }
        let months = columns.map { calendar.component(.year, from: $0.start) * 12 + calendar.component(.month, from: $0.start) - 1 }
        for every in [1, 3, 6, 12, 24, 60, 120] {
            let found = months.indices.dropFirst().filter { months[$0] / every != months[$0 - 1] / every }
            guard found.count <= 13 else { continue }
            return found.map { i in (i, months[i] / 12 != months[i - 1] / 12 || every >= 12 ? String(months[i] / 12) : columns[i].start.formatted(.dateTime.month(.abbreviated))) }
        }
        return []
    }
}

/// Somebody's weeks on their row, on the same scale for everyone.
private struct WeekLine: View {
    static let width = 156.0, height = 24.0
    let columns: [Contribution.Week], measure: Measure, highest: Int
    var body: some View {
        Canvas { context, _ in
            let step = Self.width / Double(max(columns.count, 1)), bar = min(max(1.5, step - 1), 6)
            context.fill(Path(CGRect(x: 0, y: Self.height - 1, width: Self.width, height: 1)), with: .color(Palette.line))
            for (i, week) in columns.enumerated() where measure.of(week) > 0 {
                // Cube roots, as in `WeekBars`.
                let high = max(1.5, (Self.height - 1) * cbrt(Double(measure.of(week)) / Double(max(highest, 1))))
                context.fill(Path(roundedRect: CGRect(x: (Double(i) + 0.5) * step - bar / 2, y: Self.height - high, width: bar, height: high), cornerRadius: min(1.5, bar / 3)), with: .color(measure.color))
            }
        }
        .frame(width: Self.width, height: Self.height).accessibilityHidden(true)
    }
}

/// Everybody who committed to a repository: their weeks together, and a row for each that leads to their own page.
struct ContributorList: View {
    @Environment(Store.self) private var store
    let repo: Repo
    /// How many names to ask for at least.
    @State private var amount = 0

    var body: some View {
        WithTeam(repo: repo.id) { team in
            VStack(alignment: .leading, spacing: 4) {
                // An empty repository has none, and sometimes GitHub doesn't want to count.
                if team?.weeks.isEmpty != true || team?.isCounting == true { TeamGraph(team: team).padding(.top, 6).padding(.bottom, 14) }
                let counted = team.flatMap { $0.weeks.isEmpty ? nil : $0 }, measure = counted?.measures.contains(store.measure) == true ? store.measure : .commits
                if let counted, store.span != .all || measure != .commits {
                    rows(counted.lines(store.span, measure), counted, store.span, measure)
                    if !counted.isWhole {
                        Text("GitHub counts weeks only for the \(counted.members.count) people with the most commits").font(.small).foregroundStyle(Palette.lichen).padding(.horizontal, 12).padding(.top, 10)
                    }
                } else {
                    let key = "contributors/\(repo.id)"
                    Loaded(key, amount: amount) { try await store.github().contributors(repo.id, count: amount > 0 ? amount : store.known(key)) } content: { people in
                        rows((counted ?? Team()).lines(.all, .commits, listed: people.items), counted, .all, .commits)
                        if people.hasMore { MoreRow(list: people, loading: amount > people.count) { amount = people.count + 100 } }
                        if people.items.isEmpty { Empty(text: "Nobody has committed here yet") }
                    }
                }
            }
        }
    }

    private func rows(_ lines: [Team.Line], _ team: Team?, _ span: Span, _ measure: Measure) -> some View {
        let columns = team.map { team in Dictionary(uniqueKeysWithValues: lines.compactMap { line in line.weeks.map { (line.id, team.columns($0, span, most: 52, least: span == .all ? 26 : 0)) } }) } ?? [:]
        let highest = columns.values.lazy.flatMap(\.self).map(measure.of).max() ?? 0
        return LazyVStack(spacing: 1) {
            ForEach(lines) { line in
                Row(height: 44) { store.open(.contributor(repo.id, line.id)) } content: {
                    PersonLine(person: line.person, detail: nil)
                    if let columns = columns[line.id] { WeekLine(columns: columns, measure: measure, highest: highest) }
                    Text("\(measure.number(line.amount))\(measure == .commits ? " \(measure.name(line.amount))" : "")").font(.small).foregroundStyle(measure == .commits ? Palette.lichen : measure.color).monospacedDigit().lineLimit(1).frame(width: 104, alignment: .trailing)
                }
                .help("Show what \(line.id) did in \(repo.name)")
            }
        }
    }
}

/// What one person did in a repository.
struct ContributorPage: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    let repo: String, login: String

    var body: some View {
        WithTeam(repo: repo) { team in
            let member = team?.members.first { $0.id == login }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    let person = member?.person ?? (store.kept["contributors/\(repo)"] as? Listing<Contributor>)?.items.first { $0.id == login }?.person ?? Person(login: login, avatar: nil)
                    Avatar(person: person, size: 40)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(login).font(.pageTitle).foregroundStyle(Palette.mist).lineLimit(1).textSelection(.enabled)
                        HStack(spacing: 8) {
                            Button(repo.repoName) { store.open(.repo(repo, .people)) }.buttonStyle(.plain).help("Show \(repo)")
                            if let team, let place = team.lines(.all, .commits).firstIndex(where: { $0.id == login }) { Text(team.members.count == 1 ? "The only contributor" : "#\(place + 1)\(team.isWhole ? " of \(team.members.count.formatted())" : "") by commits").monospacedDigit() }
                        }
                        .font(.small).foregroundStyle(Palette.lichen)
                    }
                    Spacer(minLength: 12)
                    if let page = person.page { Button("Profile") { openURL(page) }.buttonStyle(Solid()).help("Show \(login) on GitHub") }
                }
                .padding(.horizontal, 30).padding(.top, 16).padding(.bottom, 14).frame(maxWidth: 1040).frame(maxWidth: .infinity)
                Line()
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        if let team, !team.isCounting, member == nil {
                            Text(!team.isWhole ? "GitHub counts weeks only for the \(team.members.count) people with the most commits" : "No commits on the main branch").font(.body13).foregroundStyle(Palette.lichen).padding(.horizontal, 12).padding(.top, 6)
                        } else { TeamGraph(team: team, weeks: member?.weeks ?? []) }
                        Loaded("commits/\(repo)/\(login)", quiet: true) { try await store.github().commits(repo, by: login) } content: { commits in
                            if !commits.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Latest commits").font(.strong13).foregroundStyle(Palette.mist).frame(height: 28).padding(.horizontal, 12)
                                    LazyVStack(spacing: 1) { ForEach(commits) { row($0) } }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 40).frame(maxWidth: 1040).frame(maxWidth: .infinity)
                }
            }
        }
    }
    private func row(_ commit: Commit) -> some View {
        Row { store.open(.commit(repo, commit.id)) } content: {
            CommitGlyph().foregroundStyle(Palette.lichen)
            Text(commit.headline).foregroundStyle(Palette.mist).lineLimit(1)
            Spacer(minLength: 12)
            Text(commit.short).font(.mono).foregroundStyle(Palette.lichen)
            Text(Format.ago(commit.date)).font(.small).foregroundStyle(Palette.lichen).frame(width: 96, alignment: .trailing)
        }
    }
}
