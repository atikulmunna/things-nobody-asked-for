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
    struct Place: Equatable, Sendable { let repo: String, isPrivate: Bool, commits: Int }
    /// Sunday to Saturday each. The first and the last can be shorter.
    let weeks: [[Day]], places: [Place]
    let total: Int, activeDays: Int, lastWeeks: Int, weeksBefore: Int, busiest: Day?, weekdays: [Int]

    init(weeks: [[Day]], places: [Place]) {
        self.weeks = weeks; self.places = places
        let days = weeks.flatMap(\.self)
        func sum(_ days: some Sequence<Day>) -> Int { days.reduce(0) { $0 + $1.count } }
        total = sum(days); activeDays = days.count { $0.count > 0 }
        lastWeeks = sum(days.suffix(28)); weeksBefore = sum(days.dropLast(28).suffix(28))
        // The later one of two equally busy days.
        busiest = days.reversed().max { $0.count < $1.count }.flatMap { $0.count > 0 ? $0 : nil }
        weekdays = (0..<7).map { day in sum(days.filter { $0.weekday == day }) }
    }
}

extension API {
    struct YearAnswer: Decodable, Sendable {
        struct Viewer: Decodable, Sendable { let contributionsCollection: Everything }
        struct Everything: Decodable, Sendable { let contributionCalendar: Calendar, commitContributionsByRepository: [Share] }
        struct Calendar: Decodable, Sendable { let weeks: [Week] }
        struct Week: Decodable, Sendable { let contributionDays: [Day] }
        struct Day: Decodable, Sendable { let date: String, weekday: Int, contributionCount: Int, contributionLevel: String }
        struct Share: Decodable, Sendable { let repository: Repository, contributions: Count }
        struct Repository: Decodable, Sendable { let nameWithOwner: String, isPrivate: Bool }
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
            }, places: all.commitContributionsByRepository.map { Year.Place(repo: $0.repository.nameWithOwner, isPrivate: $0.repository.isPrivate, commits: $0.contributions.totalCount) })
        }
    }
    static let year = """
        query{viewer{contributionsCollection{contributionCalendar{weeks{contributionDays{date weekday contributionCount contributionLevel}}}
        commitContributionsByRepository(maxRepositories:5){repository{nameWithOwner isPrivate} contributions{totalCount}}}}}
        """

    /// Who you are, and the titles of your latest pull requests, which GitHub leaves out of the events.
    struct TitlesAnswer: Decodable, Sendable {
        struct Viewer: Decodable, Sendable { let login: String, pullRequests: List }
        struct List: Decodable, Sendable { let nodes: [Pull] }
        struct Pull: Decodable, Sendable { let number: Int, title: String, repository: Repository }
        struct Repository: Decodable, Sendable { let nameWithOwner: String }
        let viewer: Viewer
    }
    static let titles = """
        query{viewer{login pullRequests(first:50,orderBy:{field:UPDATED_AT,direction:DESC}){nodes{number title repository{nameWithOwner}}}}}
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
        let answer: API.YearAnswer = try await query(API.year)
        return answer.model
    }
    nonisolated func activity() async throws -> [Deed] {
        let known: API.TitlesAnswer = try await query(API.titles)
        let titles = Dictionary(known.viewer.pullRequests.nodes.map { ("\($0.repository.nameWithOwner)#\($0.number)", $0.title) }) { first, _ in first }
        return API.deeds(try await get("users/\(known.viewer.login)/events?per_page=100"), titles: titles)
    }
}
