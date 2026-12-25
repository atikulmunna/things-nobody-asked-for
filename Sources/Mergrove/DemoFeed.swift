import Foundation

/// Made-up repositories for working on the design: `MERGROVE_DEMO=1`.
struct DemoRun {
    typealias Plan = (name: String, needs: [String], steps: [(String, Double)])
    let id: Int, workflow: String, plan: [Plan]
    var start: Date
    var failing: String?
    var title: String?, branch = "main"
    var artifacts: [Artifact] = []

    func finish(of name: String) -> Double {
        guard let job = plan.first(where: { $0.name == name }) else { return 0 }
        return (job.needs.map(finish).max() ?? 0) + job.steps.reduce(0) { $0 + $1.1 }
    }

    func run(at now: Date) -> Run {
        let t = now.timeIntervalSince(start)
        var jobs: [Job] = []
        for (j, item) in plan.enumerated() {
            var clock = item.needs.map(finish).max() ?? 0
            var broken = jobs.contains { item.needs.contains($0.name) && ($0.phase == .failed || $0.phase == .skipped) }
            var steps: [Step] = []
            for (s, step) in item.steps.enumerated() {
                let phase: Phase = if broken { .skipped } else if t >= clock + step.1 { step.0 == failing ? .failed : .passed }
                    else if t >= clock { .running } else { .waiting }
                steps.append(Step(id: s, name: step.0, phase: phase, started: t >= clock ? start + clock : nil,
                                  finished: phase == .passed || phase == .failed ? start + clock + step.1 : nil))
                if phase == .failed { broken = true }
                clock += step.1
            }
            let phases = steps.map(\.phase)
            let phase: Phase = phases.contains(.failed) ? .failed : phases.allSatisfy { $0 == .skipped } ? .skipped
                : phases.allSatisfy { $0 == .passed } ? .passed : phases.allSatisfy { $0 == .waiting } ? .waiting : .running
            jobs.append(Job(id: id * 100 + j, name: item.name, phase: phase, steps: steps,
                            started: steps.first?.started, finished: steps.compactMap(\.finished).last))
        }
        let length = plan.map { finish(of: $0.name) }.max() ?? 0
        let done = jobs.allSatisfy { !$0.phase.isActive }
        let phase: Phase = t < 0 ? .waiting : !done ? .running : jobs.contains { $0.phase == .failed } ? .failed : .passed
        return Run(id: id, workflow: workflow, number: id, branch: branch, phase: phase, started: start,
                   finished: done ? jobs.compactMap(\.finished).max() : nil, title: title, jobs: jobs, artifacts: done ? artifacts : [], typical: length)
    }
}

/// An issue or pull request of the sample, with what people said about it.
struct DemoThread {
    let repo: String, number: Int, title: String, isPullRequest: Bool, state: ThreadState, author: String
    /// Hours since it was opened.
    let age: Double
    var tags: [String] = [], text = "", talk: [(who: String, text: String)] = []
    var checks: Phase?, added = 0, removed = 0, review = ReviewState.none

    var opened: Double { age * 3600 }
    /// The name its branch would have.
    var branch: String {
        let small: Set = ["a", "the", "to", "in", "on", "by", "of", "at", "for", "from", "when", "with", "how", "is", "it", "what", "s", "t", "they", "re", "before", "into", "come"]
        return title.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !small.contains($0) }.prefix(4).joined(separator: "-")
    }
    func summary(_ now: Date) -> ThreadSummary {
        ThreadSummary(repo: repo, number: number, title: title, isPullRequest: isPullRequest, state: state, author: DemoFeed.person(author), comments: talk.count,
                      updated: now - opened / 2, checks: checks, opened: now - opened, additions: added, deletions: removed, tags: tags.map(DemoFeed.tag), review: review)
    }
}

/// Made-up people and projects. The lists, the counts, the runs and the opened pages all come from here, so they agree with each other.
enum DemoFeed {
    static let you = "robin-halvard"
    static func person(_ name: String) -> Person { Person(login: name, avatar: nil) }
    static func tag(_ name: String) -> Tag {
        let hex: UInt32 = switch name {
        case "bug": 0xD73A4A
        case "idea": 0xA2EEEF
        case "docs": 0x0075CA
        case "accessibility": 0xFBCA04
        case "speed": 0xF9A03F
        case "dependencies": 0x6E7781
        default: 0x2DA44E
        }
        return Tag(name: name, hex: hex)
    }

    // MARK: Workflows

    static let tests: [DemoRun.Plan] = [
        ("Lint", [], [("Check out code", 3), ("Lint", 9)]),
        ("Test", [], [("Check out code", 3), ("Install packages", 12), ("Unit tests", 18), ("Integration tests", 22)]),
        ("Build", ["Lint", "Test"], [("Compile", 14), ("Upload build", 6)]),
    ]
    static let site: [DemoRun.Plan] = [("Publish", [], [("Check out code", 5), ("Build pages", 40), ("Publish", 15)])]
    static let shop: [DemoRun.Plan] = [
        ("Type check", [], [("Check out code", 3), ("Install packages", 21), ("Type check", 17)]),
        ("Unit tests", [], [("Check out code", 3), ("Install packages", 20), ("Unit tests", 26)]),
        ("Browser tests", ["Type check"], [("Check out code", 3), ("Start the shop", 11), ("Browser tests", 58)]),
        ("Preview", ["Type check", "Unit tests"], [("Build pages", 34), ("Publish", 9)]),
    ]
    static let books: [DemoRun.Plan] = [
        ("Lint", [], [("Check out code", 3), ("Lint", 8)]),
        ("Test on macOS", [], [("Check out code", 4), ("Compile", 41), ("Unit tests", 19), ("Integration tests", 27)]),
        ("Test on Linux", [], [("Check out code", 3), ("Compile", 52), ("Unit tests", 16)]),
        ("Migrations", ["Lint"], [("Start a database", 9), ("Migrate up and down", 14)]),
        ("Build", ["Test on macOS", "Test on Linux"], [("Compile", 48), ("Upload build", 6)]),
    ]
    /// What runs in a repository. The others have no workflows.
    static func workflow(_ repo: String) -> (name: String, plan: [DemoRun.Plan])? {
        switch repo {
        case "northwind/storefront": ("Deploy", shop)
        case "northwind/ledger", "northwind/mobile": ("Tests", books)
        case "robin-halvard/field-notes", "northwind/runbooks", "northwind/design-tokens", "openshore-data/harbor-map": ("Publish", site)
        case "robin-halvard/dotfiles", "robin-halvard/sourdough", "robin-halvard/tiny-synth", "robin-halvard/advent-of-code", "robin-halvard/tide-tables", "robin-halvard/boat-budget",
             "robin-halvard/stargazer", "northwind/tidepool", "northwind/infra": nil
        default: ("Tests", tests)
        }
    }

    /// The latest run of each repository. Some are still going when the app starts.
    static func runs(_ now: Date) -> [String: DemoRun] {
        func latest(_ repo: String, _ id: Int, _ start: Date, _ title: String, failing: String? = nil, artifacts: [Artifact] = []) -> DemoRun {
            let workflow = workflow(repo) ?? ("Tests", tests)
            return DemoRun(id: id, workflow: workflow.name, plan: workflow.plan, start: start, failing: failing, title: title, artifacts: artifacts)
        }
        return [
            "northwind/atlas-api": latest("northwind/atlas-api", 812, now - 24, "Round coordinates to six places"),
            "northwind/storefront": latest("northwind/storefront", 1290, now - 71, "Keep the cart when signing in"),
            "northwind/ledger": latest("northwind/ledger", 344, now - 1500, "Show who booked an entry", failing: "Integration tests",
                                       artifacts: [Artifact(id: 1, name: "test-report", size: 1_840_000, expired: false), Artifact(id: 2, name: "crash-logs", size: 212_000, expired: false)]),
            "robin-halvard/tidepool": latest("robin-halvard/tidepool", 77, now + 7, "Refresh the widget after waking"),
            "robin-halvard/field-notes": latest("robin-halvard/field-notes", 58, now - 11_000, "New post on tide tables"),
            "robin-halvard/harbor-cam": latest("robin-halvard/harbor-cam", 126, now - 2_400, "Keep one frame a minute at night", artifacts: [Artifact(id: 3, name: "harbor-cam-arm64", size: 7_900_000, expired: false)]),
            "robin-halvard/gpx-tidy": latest("robin-halvard/gpx-tidy", 203, now - 5_800, "Read tracks without timestamps"),
            "robin-halvard/kite-forecast": latest("robin-halvard/kite-forecast", 91, now - 86_000, "Use the wind at ten metres"),
            "robin-halvard/knots": latest("robin-halvard/knots", 64, now - 240_000, "Add the Zeppelin bend"),
            "robin-halvard/inkwell": latest("robin-halvard/inkwell", 39, now - 400_000, "Search inside entries"),
            "robin-halvard/birdsong": latest("robin-halvard/birdsong", 112, now - 620_000, "Tell the willow tit from the marsh tit"),
            "robin-halvard/pocket-ferry": latest("robin-halvard/pocket-ferry", 48, now - 1_100_000, "Add the winter timetable"),
            "northwind/runbooks": latest("northwind/runbooks", 412, now - 20_000, "What to do when tiles are slow"),
            "northwind/design-tokens": latest("northwind/design-tokens", 88, now - 60_000, "Darker focus ring"),
            "northwind/search-index": latest("northwind/search-index", 531, now - 7_200, "Match words with and without a hyphen"),
            "northwind/mobile": latest("northwind/mobile", 977, now - 3_100, "Scan a parcel with the camera"),
            "openshore-data/tide-tables": latest("openshore-data/tide-tables", 1604, now - 13_000, "Update 212 harbours"),
            "openshore-data/harbor-map": latest("openshore-data/harbor-map", 149, now - 300_000, "Show depth lines"),
            "lena-stormberg/stargazer": latest("lena-stormberg/stargazer", 71, now - 700_000, "Brighter Milky Way"),
        ]
    }

    // MARK: Repositories

    /// On Home, in this order.
    static let pins = ["northwind/atlas-api", "northwind/storefront", "northwind/ledger", "robin-halvard/tidepool", "robin-halvard/field-notes", "robin-halvard/dotfiles",
                       "robin-halvard/harbor-cam", "robin-halvard/gpx-tidy"]

    static func repos(_ now: Date) -> [Repo] {
        func repo(_ id: String, _ about: String?, _ language: String, pushed ago: Double, isPrivate: Bool = false, parent: String? = nil, stars: Int = 0) -> Repo {
            let open = threads.filter { $0.repo == id && ($0.state == .open || $0.state == .draft) }
            return Repo(id: id, about: about, language: language, isPrivate: isPrivate, canWrite: true, canManage: id.hasPrefix(you + "/"), pushed: now - ago, parent: parent, commit: runs(now)[id]?.title, defaultBranch: "main",
                        pullRequests: open.count { $0.isPullRequest }, issues: open.count { !$0.isPullRequest }, stars: stars, checked: true, ownerIsOrganization: ["northwind", "openshore-data"].contains(id.split(separator: "/")[0]))
        }
        return [
            repo("robin-halvard/tidepool", "Tides and weather in a small desktop widget", "Swift", pushed: 30, stars: 1284),
            repo("robin-halvard/harbor-cam", "Time-lapse camera for a Raspberry Pi and a view of the sea", "Rust", pushed: 2_400, stars: 312),
            repo("robin-halvard/gpx-tidy", "Cleans up GPS tracks before you share them", "Python", pushed: 5_800, stars: 96),
            repo("robin-halvard/field-notes", "My site: walks, birds and the odd recipe", "HTML", pushed: 11_000, stars: 7),
            repo("robin-halvard/kite-forecast", "Is there enough wind after work?", "TypeScript", pushed: 86_000, stars: 41),
            repo("robin-halvard/knots", "Forty knots, drawn step by step, without a connection", "Kotlin", pushed: 240_000, stars: 228),
            repo("robin-halvard/dotfiles", "Shell, editor and Git settings", "Shell", pushed: 310_000),
            repo("robin-halvard/inkwell", "A journal that never leaves the Mac", "Swift", pushed: 400_000, isPrivate: true),
            repo("robin-halvard/birdsong", "Guesses which bird that was, from ten seconds of sound", "Python", pushed: 620_000, stars: 640),
            repo("robin-halvard/pocket-ferry", "When does the last ferry leave?", "Swift", pushed: 1_100_000),
            repo("robin-halvard/sourdough", "Hydration calculator and a log of the starter", "JavaScript", pushed: 1_900_000, stars: 18),
            repo("robin-halvard/tiny-synth", "A synthesizer in 400 lines", "C", pushed: 4_700_000, stars: 2310),
            repo("robin-halvard/tide-tables", "Tide predictions for 2,400 harbours, free to use", "Python", pushed: 2_600_000, parent: "openshore-data/tide-tables"),
            repo("robin-halvard/boat-budget", "What the boat really costs", "Python", pushed: 3_300_000, isPrivate: true),
            repo("robin-halvard/stargazer", "Tonight's sky from your own coordinates", "C++", pushed: 6_100_000, parent: "lena-stormberg/stargazer"),
            repo("robin-halvard/advent-of-code", "A bit late every day", "Rust", pushed: 9_800_000),
            repo("northwind/atlas-api", "Routing and map tiles service", "Go", pushed: 90, stars: 3870),
            repo("northwind/storefront", "Customer web shop", "TypeScript", pushed: 240, stars: 54),
            repo("northwind/ledger", "Double-entry bookkeeping", "Swift", pushed: 1_500, isPrivate: true),
            repo("northwind/mobile", "The courier app: parcels, routes and signatures", "Kotlin", pushed: 3_100, isPrivate: true),
            repo("northwind/search-index", "Finds products while you type", "Rust", pushed: 7_200, stars: 419),
            repo("northwind/runbooks", "What to do when something breaks at night", "Markdown", pushed: 20_000),
            repo("northwind/design-tokens", "Colors, type and spacing for every Northwind product", "CSS", pushed: 60_000, stars: 133),
            repo("northwind/tidepool", "Tides and weather in a small desktop widget", "Swift", pushed: 90_000, parent: "robin-halvard/tidepool"),
            repo("northwind/infra", "Servers, networks and who may touch them", "HCL", pushed: 170_000, isPrivate: true),
            repo("openshore-data/tide-tables", "Tide predictions for 2,400 harbours, free to use", "Python", pushed: 13_000, stars: 905),
            repo("openshore-data/harbor-map", "Depths, moorings and fuel on one chart", "TypeScript", pushed: 300_000, stars: 276),
            repo("lena-stormberg/stargazer", "Tonight's sky from your own coordinates", "C++", pushed: 700_000, stars: 1560),
        ]
    }

    // MARK: Lists

    static func thread(_ repo: String, _ number: Int) -> DemoThread? { threads.first { $0.repo == repo && $0.number == number } }
    private static func pick(_ now: Date, _ found: [(String, Int)]) -> [ThreadSummary] { found.compactMap { thread($0.0, $0.1)?.summary(now) } }
    static func waiting(_ now: Date) -> [ThreadSummary] {
        pick(now, [("northwind/storefront", 1288), ("northwind/ledger", 88), ("robin-halvard/gpx-tidy", 46), ("robin-halvard/tidepool", 21)])
    }
    static func mine(_ now: Date) -> [ThreadSummary] {
        threads.filter { $0.isPullRequest && $0.author == you && ($0.state == .open || $0.state == .draft) }.sorted { $0.age < $1.age }.map { $0.summary(now) }
    }
    static func deeds(_ now: Date) -> [Deed] {
        func deed(_ kind: Deed.Kind, _ text: String, _ repo: String, ago: Double, _ route: Route? = nil) -> Deed { Deed(id: text + repo, kind: kind, text: text, repo: repo, date: now - ago, route: route ?? .repo(repo)) }
        // What you did to your own pull requests and issues follows from the lists.
        let own = threads.filter { $0.author == you }.map { t in
            let done = t.state == .merged ? "Merged" : t.state == .closed ? "Closed" : "Opened"
            return deed(t.state == .merged ? .merge : t.isPullRequest ? .pull : .issue, "\(done) \(t.title)", t.repo, ago: t.state == .open || t.state == .draft ? t.opened : t.opened / 2, .thread(t.repo, t.number))
        }
        return (own + [deed(.push, "Pushed to main and night-sky", "robin-halvard/harbor-cam", ago: 2_300), deed(.push, "Pushed to main", "robin-halvard/dotfiles", ago: 3 * 86_400),
                       deed(.release, "Published Atlas 3.4", "northwind/atlas-api", ago: 90_000, .release("northwind/atlas-api", 34))]).sorted { $0.date > $1.date }
    }
    /// What you did in other people's repositories. The commits agree with the year on Home.
    static func part(_ repo: String, _ now: Date) -> Contribution {
        let own = threads.filter { $0.repo == repo && $0.isPullRequest && $0.author == you }, seed = repo.utf8.reduce(7) { ($0 &* 31 &+ Int($1)) & 0xFFFF }
        let commits = year(now).places.first { $0.repo == repo }?.commits ?? 6 + seed % 40
        return Contribution(pulls: own.count, merged: own.count { $0.state == .merged }, work: Contribution.Work(weeks: weeks(commits, seed, now), everyone: commits * (3 + seed % 4) + 11))
    }
    /// So many commits over the last year, the same every time.
    static func weeks(_ commits: Int, _ seed: Int, _ now: Date) -> [Contribution.Week] {
        var left = commits
        // Sunday, like GitHub's weeks.
        let latest = Calendar.current.startOfDay(for: now) + 43_200 - Double(Calendar.current.component(.weekday, from: now) - 1) * 86_400
        var weeks: [Contribution.Week] = []
        for i in 0..<52 {
            let chance = (seed &+ i &* i &* 13 &+ i &* 57) & 0x3FF, commits = i == 51 ? left : (24...26).contains(i) || chance % 4 == 0 ? 0 : min(left, 1 + chance % max(11, commits / 17))
            left -= commits
            weeks.append(Contribution.Week(start: latest - Double(i) * 604_800, commits: commits, added: commits * (18 + chance % 70), removed: commits * (4 + chance % 31)))
            if left == 0 { break }
        }
        return weeks.reversed()
    }
    /// Quiet in the summer and at weekends, and the same every time.
    static func year(_ now: Date) -> Year {
        let calendar = Calendar(identifier: .gregorian), today = calendar.startOfDay(for: now) + 43_200, start = -(364 + calendar.component(.weekday, from: today) - 1)
        var weeks: [[Year.Day]] = []
        for i in start...0 {
            guard let date = calendar.date(byAdding: .day, value: i, to: today) else { continue }
            let weekday = calendar.component(.weekday, from: date) - 1, chance = (i &* i &* 31 &+ i &* 17) & 0x3FF, away = (-190 ... -172).contains(i)
            let count = away || chance % 5 == 0 ? 0 : weekday == 0 || weekday == 6 ? max(0, chance % 9 - 5) : chance % 12 + (chance > 880 ? 14 : 0)
            if weekday == 0 || weeks.isEmpty { weeks.append([]) }
            weeks[weeks.count - 1].append(Year.Day(date: date, weekday: weekday, count: count, level: count == 0 ? 0 : count < 5 ? 1 : count < 9 ? 2 : count < 14 ? 3 : 4))
        }
        return Year(weeks: weeks, places: [("northwind/storefront", 312, false), ("northwind/ledger", 247, true), ("robin-halvard/tidepool", 188, false), ("northwind/atlas-api", 141, false), ("robin-halvard/harbor-cam", 64, false),
                                          ("robin-halvard/gpx-tidy", 58, false), ("robin-halvard/kite-forecast", 41, false), ("robin-halvard/birdsong", 37, false), ("robin-halvard/field-notes", 22, false), ("robin-halvard/knots", 19, false)]
            .map { place in Year.Place(repo: place.0, isPrivate: place.2, commits: place.1, language: repos(now).first { $0.id == place.0 }?.language) }, before: 1_204)
    }
    /// Mornings at work, evenings at home.
    static let hours = [9, 3, 1, 0, 0, 2, 11, 28, 64, 97, 121, 104, 38, 59, 92, 88, 71, 49, 22, 31, 57, 74, 52, 24]
    static func inbox(_ now: Date) -> [InboxItem] {
        func item(_ repo: String, _ number: Int, _ reason: String, ago: Double, read: Bool = false) -> InboxItem {
            let found = thread(repo, number)
            return InboxItem(id: "\(repo)#\(number)", isPullRequest: found?.isPullRequest ?? false, title: found?.title ?? "", repo: repo, reason: reason, date: now - ago,
                             target: .thread(repo, number), isUpToYou: reason == "Review requested" || reason == "Assigned to you", isRead: read)
        }
        func other(_ repo: String, _ title: String, _ reason: String, ago: Double, _ target: Route) -> InboxItem {
            InboxItem(id: title, isPullRequest: false, title: title, repo: repo, reason: reason, date: now - ago, target: target)
        }
        let shop = "northwind/storefront", atlas = "northwind/atlas-api", ledger = "northwind/ledger", tidepool = "robin-halvard/tidepool"
        return [
            item(shop, 1288, "Review requested", ago: 400),
            other(ledger, "Tests workflow run failed for main branch", "Workflow finished", ago: 1_440, .run(ledger, 344)),
            item(atlas, 402, "Mentioned", ago: 2_900),
            item("robin-halvard/gpx-tidy", 46, "Review requested", ago: 4_100),
            item(shop, 1281, "New reply", ago: 5_200),
            item(ledger, 88, "Assigned to you", ago: 7_800),
            item(tidepool, 21, "Review requested", ago: 11_500),
            item(atlas, 431, "New activity on yours", ago: 16_000),
            item(shop, 1290, "Mentioned", ago: 24_000),
            item(ledger, 97, "New activity on yours", ago: 41_000),
            item(tidepool, 19, "New reply", ago: 66_000),
            other(atlas, "Atlas 3.4", "You follow this", ago: 90_000, .release(atlas, 34)),
            item("openshore-data/tide-tables", 318, "New reply", ago: 130_000),
            item("robin-halvard/harbor-cam", 32, "New activity on yours", ago: 180_000),
            item(shop, 1274, "New reply", ago: 190_000, read: true),
            item(atlas, 424, "You closed or merged this", ago: 215_000, read: true),
            item(shop, 1273, "New activity on yours", ago: 245_000, read: true),
            item(ledger, 95, "Mentioned", ago: 288_000, read: true),
            item(tidepool, 17, "You closed or merged this", ago: 310_000, read: true),
            item(atlas, 421, "Review requested", ago: 340_000, read: true),
            item(shop, 1266, "Mentioned", ago: 400_000, read: true),
            item(ledger, 90, "You closed or merged this", ago: 520_000, read: true),
            item(tidepool, 16, "New reply", ago: 610_000, read: true),
        ]
    }
}
