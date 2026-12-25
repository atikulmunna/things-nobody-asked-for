import Foundation

/// One thing you did on GitHub lately, and what a click on it opens.
struct Deed: Identifiable, Equatable, Sendable {
    enum Kind: Sendable { case push, release, pull, merge, issue, comment, start }
    let id: String, kind: Kind, text: String, repo: String, date: Date, route: Route
}

/// Your last twelve months, as GitHub counts them.
struct Year: Equatable, Sendable {
    /// Level 0 is a day without anything, 4 one of your busiest. The first weekday, 0, is Sunday.
    struct Day: Equatable, Sendable { let date: Date, weekday: Int, count: Int, level: Int }
    struct Place: Equatable, Sendable { let repo: String, isPrivate: Bool, commits: Int; var language: String? = nil }
    /// Commits in the repositories that are mostly written in it. Without a name, everything else together.
    struct Language: Equatable, Sendable { let name: String?, commits: Int, share: Double }
    /// Days in a row with something on each.
    struct Streak: Equatable, Sendable { var days = 0; var end: Date? }
    /// Sunday to Saturday each. The first and the last can be shorter.
    let weeks: [[Day]], places: [Place]
    let total: Int, activeDays: Int, lastWeeks: Int, weeksBefore: Int, busiest: Day?, weekdays: [Int]
    let longest: Streak, current: Int, languages: [Language]
    /// The contributions of the twelve months before.
    let before: Int?
    /// GitHub left your private repositories out, because the login may not see your profile.
    var isPublicOnly = false

    /// `places` are all of them, the most used one first.
    init(weeks: [[Day]], places: [Place], before: Int? = nil) {
        self.weeks = weeks; self.places = Array(places.prefix(5)); self.before = before
        let days = weeks.flatMap(\.self)
        func sum(_ days: some Sequence<Day>) -> Int { days.reduce(0) { $0 + $1.count } }
        total = sum(days); activeDays = days.count { $0.count > 0 }
        lastWeeks = sum(days.suffix(28)); weeksBefore = sum(days.dropLast(28).suffix(28))
        // The later one of two equally busy days.
        busiest = days.reversed().max { $0.count < $1.count }.flatMap { $0.count > 0 ? $0 : nil }
        weekdays = (0..<7).map { day in sum(days.filter { $0.weekday == day }) }
        var run = 0, best = Streak()
        for day in days { run = day.count > 0 ? run + 1 : 0; if run > 0, run >= best.days { best = Streak(days: run, end: day.date) } }
        longest = best
        // Today isn't over yet, so an empty one doesn't end it.
        current = (days.last?.count == 0 ? days.dropLast() : days[...]).reversed().prefix { $0.count > 0 }.count
        let all = places.reduce(0) { $0 + $1.commits }, named = Dictionary(grouping: places.filter { $0.language != nil }) { $0.language ?? "" }
            .map { ($0.key, $0.value.reduce(0) { $0 + $1.commits }) }.sorted { ($0.1, $1.0) > ($1.1, $0.0) }.prefix(5)
        let rest = all - named.reduce(0) { $0 + $1.1 }
        languages = all == 0 || named.isEmpty ? [] : (named.map { ($0.0 as String?, $0.1) } + (rest > 0 ? [(nil, rest)] : [])).map { Language(name: $0.0, commits: $0.1, share: Double($0.1) / Double(all)) }
    }
}

extension API {
    struct YearAnswer: Decodable, Sendable {
        struct Viewer: Decodable, Sendable { let contributionsCollection: Everything, before: Before? }
        struct Before: Decodable, Sendable { struct Calendar: Decodable, Sendable { let totalContributions: Int }; let contributionCalendar: Calendar }
        struct Language: Decodable, Sendable { let name: String }
        struct Everything: Decodable, Sendable { let contributionCalendar: Calendar, commitContributionsByRepository: [Share] }
        struct Calendar: Decodable, Sendable { let weeks: [Week] }
        struct Week: Decodable, Sendable { let contributionDays: [Day] }
        struct Day: Decodable, Sendable { let date: String, weekday: Int, contributionCount: Int, contributionLevel: String }
        struct Share: Decodable, Sendable { let repository: Repository, contributions: Count }
        struct Repository: Decodable, Sendable { let nameWithOwner: String, isPrivate: Bool, primaryLanguage: Language? }
        struct Count: Decodable, Sendable { let totalCount: Int }
        let viewer: Viewer

        var model: Year {
            let all = viewer.contributionsCollection, levels = ["NONE", "FIRST_QUARTILE", "SECOND_QUARTILE", "THIRD_QUARTILE", "FOURTH_QUARTILE"]
            return Year(weeks: all.contributionCalendar.weeks.map { week in
                week.contributionDays.compactMap { day in
                    // A day of the calendar, not a moment: midday is on that day wherever you are.
                    let parts = day.date.split(separator: "-").compactMap { Int($0) }
                    guard parts.count == 3, let date = Foundation.Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) else { return nil }
                    return Year.Day(date: date, weekday: day.weekday, count: day.contributionCount, level: levels.firstIndex(of: day.contributionLevel) ?? 0)
                }
            }, places: all.commitContributionsByRepository.map { Year.Place(repo: $0.repository.nameWithOwner, isPrivate: $0.repository.isPrivate, commits: $0.contributions.totalCount, language: $0.repository.primaryLanguage?.name) }, before: viewer.before?.contributionCalendar.totalContributions)
        }
    }
    static let year = """
        query($a:DateTime!,$b:DateTime!){viewer{contributionsCollection{contributionCalendar{weeks{contributionDays{date weekday contributionCount contributionLevel}}}
        commitContributionsByRepository(maxRepositories:100){repository{nameWithOwner isPrivate primaryLanguage{name}} contributions{totalCount}}}
        before:contributionsCollection(from:$a,to:$b){contributionCalendar{totalContributions}}}}
        """

    /// Where you committed most, to look at the times of those commits.
    struct BusyAnswer: Decodable, Sendable {
        struct Viewer: Decodable, Sendable { let id: String, contributionsCollection: Everything }
        struct Everything: Decodable, Sendable { let commitContributionsByRepository: [Share] }
        struct Share: Decodable, Sendable { let repository: Repository }
        struct Repository: Decodable, Sendable { let nameWithOwner: String }
        let viewer: Viewer
    }
    static let busy = "query{viewer{id contributionsCollection{commitContributionsByRepository(maxRepositories:20){repository{nameWithOwner}}}}}"
    struct TimesAnswer: Decodable, Sendable {
        struct Repository: Decodable, Sendable { let defaultBranchRef: Branch? }
        struct Branch: Decodable, Sendable { let target: Target? }
        struct Target: Decodable, Sendable { let history: History? }
        struct History: Decodable, Sendable { let pageInfo: Viewer.PageInfo, nodes: [Commit] }
        struct Commit: Decodable, Sendable { let authoredDate: Date }
        let repository: Repository?
        var history: History? { repository?.defaultBranchRef?.target?.history }
    }
    static let times = """
        query($o:String!,$n:String!,$i:ID!,$s:GitTimestamp!,$c:String){repository(owner:$o,name:$n){defaultBranchRef{target{... on Commit{
        history(first:100,after:$c,author:{id:$i},since:$s){pageInfo{hasNextPage endCursor} nodes{authoredDate}}}}}}}
        """

    /// The titles of your latest pull requests, which GitHub leaves out of the events.
    struct TitlesAnswer: Decodable, Sendable {
        struct Viewer: Decodable, Sendable { let pullRequests: List }
        struct List: Decodable, Sendable { let nodes: [Pull] }
        struct Pull: Decodable, Sendable { let number: Int, title: String, repository: Repository }
        struct Repository: Decodable, Sendable { let nameWithOwner: String }
        let viewer: Viewer
    }
    static let titles = """
        query{viewer{pullRequests(first:50,orderBy:{field:UPDATED_AT,direction:DESC}){nodes{number title repository{nameWithOwner}}}}}
        """

    struct Doing: Decodable, Sendable {
        struct Repository: Decodable, Sendable { let name: String }
        struct Pull: Decodable, Sendable { let number: Int }
        struct Issue: Decodable, Sendable { struct Mark: Decodable, Sendable {}; let number: Int, title: String, pullRequest: Mark? }
        struct Release: Decodable, Sendable { let id: Int, name: String?, tagName: String }
        struct Payload: Decodable, Sendable { let action: String?, ref: String?, refType: String?, head: String?, pullRequest: Pull?, issue: Issue?, release: Release? }
        let type: String, repo: Repository, createdAt: Date, payload: Payload
    }

    /// Newest first, and short: a day's pushes to one repository are one row, and so is all that happened to one pull request or issue.
    static func deeds(_ events: [Doing], titles: [String: String] = [:]) -> [Deed] {
        var deeds: [Deed] = [], known = Set<String>(), branches: [String: [String]] = [:]
        // GitHub doesn't keep them in order.
        for event in events.sorted(by: { $0.createdAt > $1.createdAt }) {
            let repo = event.repo.name, payload = event.payload
            func add(_ id: String, _ kind: Deed.Kind, _ text: String, _ route: Route) {
                guard known.insert(id).inserted else { return }
                deeds.append(Deed(id: id, kind: kind, text: text, repo: repo, date: event.createdAt, route: route))
            }
            func thread(_ number: Int, _ kind: Deed.Kind, _ verb: String, _ title: String? = nil) {
                add("\(repo)#\(number)", kind, "\(verb) \(title ?? titles["\(repo)#\(number)"] ?? "#\(number)")", .thread(repo, number))
            }
            switch (event.type, payload.action) {
            case ("PushEvent", _),
                 ("CreateEvent", _) where payload.refType == "branch":
                guard let ref = payload.ref, !ref.hasPrefix("refs/tags/") else { continue }
                let branch = ref.replacing("refs/heads/", with: ""), id = "\(repo) \(Calendar.current.startOfDay(for: event.createdAt).timeIntervalSince1970)"
                if branches[id]?.contains(branch) != true { branches[id, default: []].append(branch) }
                add(id, .push, "", payload.head.map { .commit(repo, $0) } ?? .repo(repo, .code, ref: branch))
            case ("CreateEvent", _) where payload.refType == "repository": add("\(repo) created", .start, "Created \(repo.repoName)", .repo(repo))
            case ("ReleaseEvent", "published"):
                guard let release = payload.release else { continue }
                let name = release.name.flatMap { $0.isEmpty ? nil : $0 } ?? release.tagName
                // One that was published again keeps only its newest place.
                add("\(repo) \(name)", .release, "Published \(name)", .release(repo, release.id))
            case ("PullRequestEvent", let action?):
                guard let number = payload.pullRequest?.number, let verb = ["opened": "Opened", "reopened": "Reopened", "merged": "Merged", "closed": "Closed"][action] else { continue }
                thread(number, action == "merged" ? .merge : .pull, verb)
            case ("PullRequestReviewEvent", _): if let number = payload.pullRequest?.number { thread(number, .pull, "Reviewed") }
            case ("IssuesEvent", let action?):
                guard let issue = payload.issue, let verb = ["opened": "Opened", "reopened": "Reopened", "closed": "Closed"][action] else { continue }
                thread(issue.number, .issue, verb, issue.title)
            case ("IssueCommentEvent", "created"): if let issue = payload.issue { thread(issue.number, .comment, "Commented on", issue.title) }
            default: continue
            }
        }
        return deeds.map { deed in
            guard deed.kind == .push, let names = branches[deed.id] else { return deed }
            return Deed(id: deed.id, kind: .push, text: "Pushed to \(Format.names(names))", repo: deed.repo, date: deed.date, route: deed.route)
        }
    }
}

extension Format {
    /// "main", "main and dev", "main, dev and docs", "main, dev and 3 more".
    static func names(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.count > 3 ? "\(names[0]), \(names[1]) and \(names.count - 2) more" : names.dropLast().joined(separator: ", ") + " and \(names[names.count - 1])"
    }
}

extension GitHubClient {
    nonisolated func year() async throws -> Year {
        let year = 365 * 86_400.0
        let answer: API.YearAnswer = try await query(API.year, ["a": (Date.now - 2 * year).ISO8601Format(), "b": (Date.now - year).ISO8601Format()])
        var model = answer.model
        model.isPublicOnly = await !countsPrivateWork
        return model
    }
    /// Your commits of the last twelve months by the hour of the day on this Mac's clock, from the twenty repositories with most of them.
    nonisolated func hours(calendar: Calendar = .current) async throws -> [Int] {
        let busy: API.BusyAnswer = try await query(API.busy), since = (Date.now - 365 * 86_400).ISO8601Format()
        return try await withThrowingTaskGroup(of: [Date].self) { group in
            for share in busy.viewer.contributionsCollection.commitContributionsByRepository {
                group.addTask {
                    let parts = share.repository.nameWithOwner.split(separator: "/").map(String.init)
                    var times: [Date] = [], next: String?
                    // Five hundred from each say enough.
                    for _ in 0..<5 {
                        var variables: [String: any Sendable] = ["o": parts[0], "n": parts[parts.count - 1], "i": busy.viewer.id, "s": since]
                        if let next { variables["c"] = next }
                        let answer: API.TimesAnswer = try await self.query(API.times, variables)
                        guard let history = answer.history else { break }
                        times += history.nodes.map(\.authoredDate)
                        guard history.pageInfo.hasNextPage, let cursor = history.pageInfo.endCursor else { break }
                        next = cursor
                    }
                    return times
                }
            }
            return try await group.reduce(into: Array(repeating: 0, count: 24)) { hours, times in for time in times { hours[calendar.component(.hour, from: time)] += 1 } }
        }
    }
    nonisolated func activity(of login: String) async throws -> [Deed] {
        async let events: [API.Doing] = get("users/\(login)/events?per_page=100")
        async let known: API.TitlesAnswer = query(API.titles)
        let titles = Dictionary(try await known.viewer.pullRequests.nodes.map { ("\($0.repository.nameWithOwner)#\($0.number)", $0.title) }) { first, _ in first }
        return API.deeds(try await events, titles: titles)
    }
}
