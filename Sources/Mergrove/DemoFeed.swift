import Foundation

/// Made-up repositories for working on the design: `MERGROVE_DEMO=1`.
struct DemoRun {
    typealias Plan = (name: String, needs: [String], steps: [(String, Double)])
    let id: Int, workflow: String, plan: [Plan]
    var start: Date
    var failing: String?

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
            jobs.append(Job(id: j, name: item.name, phase: phase, steps: steps,
                            started: steps.first?.started, finished: steps.compactMap(\.finished).last))
        }
        let length = plan.map { finish(of: $0.name) }.max() ?? 0
        let done = jobs.allSatisfy { !$0.phase.isActive }
        let phase: Phase = t < 0 ? .waiting : !done ? .running : jobs.contains { $0.phase == .failed } ? .failed : .passed
        return Run(id: id, workflow: workflow, number: id, branch: "main", phase: phase, started: start,
                   finished: done ? jobs.compactMap(\.finished).max() : nil, jobs: jobs, typical: length)
    }
}

enum DemoFeed {
    static let tests: [DemoRun.Plan] = [
        ("Lint", [], [("Check out code", 3), ("Lint", 9)]),
        ("Test", [], [("Check out code", 3), ("Install packages", 12), ("Unit tests", 18), ("Integration tests", 22)]),
        ("Build", ["Lint", "Test"], [("Compile", 14), ("Upload build", 6)]),
    ]
    static let site: [DemoRun.Plan] = [("Publish", [], [("Check out code", 5), ("Build pages", 40), ("Publish", 15)])]

    static func runs(_ now: Date) -> [String: DemoRun] {
        [
            "northwind/atlas-api": DemoRun(id: 812, workflow: "Tests", plan: tests, start: now - 24),
            "northwind/storefront": DemoRun(id: 1290, workflow: "Deploy", plan: site, start: now - 48),
            "northwind/ledger": DemoRun(id: 344, workflow: "Tests", plan: tests, start: now - 1500, failing: "Integration tests"),
            "sample-user/tidepool": DemoRun(id: 77, workflow: "Tests", plan: tests, start: now + 7),
            "sample-user/field-notes": DemoRun(id: 58, workflow: "Publish", plan: site, start: now - 11_000),
        ]
    }

    static func repos(_ now: Date) -> [Repo] {
        [
            Repo(id: "northwind/atlas-api", about: "Routing and tiles service", language: "Go", pushed: now - 90,
                 commit: "Cache tile lookups per region", pullRequests: 4, issues: 12, checked: true),
            Repo(id: "northwind/storefront", about: "Customer web shop", language: "TypeScript", pushed: now - 240,
                 commit: "Move checkout to the new form", pullRequests: 9, issues: 31, checked: true),
            Repo(id: "northwind/ledger", about: "Double-entry bookkeeping", language: "Swift", isPrivate: true, pushed: now - 1500,
                 commit: "Round currency at the edge only", pullRequests: 2, issues: 7, checked: true),
            Repo(id: "sample-user/tidepool", about: "Small weather widget", language: "Swift", pushed: now - 30,
                 commit: "Read pressure in hPa", pullRequests: 1, issues: 3, checked: true),
            Repo(id: "sample-user/field-notes", about: "Personal site", language: "HTML", pushed: now - 11_000,
                 commit: "New post on tide tables", issues: 1, checked: true),
            Repo(id: "sample-user/dotfiles", language: "Shell", pushed: now - 310_000, commit: "Drop unused aliases", checked: true),
            Repo(id: "northwind/tidepool", about: "Small weather widget", language: "Swift", pushed: now - 90_000, parent: "sample-user/tidepool", checked: true),
            Repo(id: "northwind/runbooks", about: "On-call notes", language: "Markdown", pushed: now - 600_000, issues: 4, checked: true),
        ]
    }

    static func inbox(_ now: Date) -> [InboxItem] {
        func item(_ title: String, _ repo: String, _ reason: String, ago: Double, _ target: Route, isPullRequest: Bool = false, isUpToYou: Bool = false) -> InboxItem {
            InboxItem(id: title, isPullRequest: isPullRequest, title: title, repo: repo, reason: reason, date: now - ago, target: target, isUpToYou: isUpToYou)
        }
        let shop = "northwind/storefront", atlas = "northwind/atlas-api", ledger = "northwind/ledger"
        return [
            item("Move checkout to the new form", shop, "Review requested", ago: 400, .thread(shop, 1288), isPullRequest: true, isUpToYou: true),
            item("Tests workflow run failed for main branch", ledger, "Workflow finished", ago: 1440, .repo(ledger, .runs)),
            item("Tiles flicker when zooming quickly", atlas, "Mentioned", ago: 2900, .thread(atlas, 402)),
            item("Keep the cart when signing in", shop, "New reply", ago: 5200, .thread(shop, 1281), isPullRequest: true),
            item("Totals differ by one cent on refunds", ledger, "Assigned to you", ago: 7800, .thread(ledger, 88), isUpToYou: true),
            item("Atlas 3.4", atlas, "You follow this", ago: 90_000, .release(atlas, 34)),
        ]
    }

    static func waiting(_ now: Date) -> [ThreadSummary] {
        [thread("northwind/storefront", 1288, "Move checkout to the new form", by: "mira-l", at: now - 9000, checks: .passed, added: 214, removed: 96, tag: Tag(name: "checkout", hex: 0x0E8A16), review: .needed, comments: 4),
         thread("northwind/ledger", 88, "Totals differ by one cent on refunds", isPullRequest: false, by: "tomasz-w", at: now - 7800, tag: Tag(name: "bug", hex: 0xD73A4A), comments: 3)]
    }
    static func mine(_ now: Date) -> [ThreadSummary] {
        [thread("northwind/atlas-api", 431, "Cache tile lookups per region", at: now - 20_000, checks: .running, added: 88, removed: 12, review: .approved, comments: 2),
         thread("northwind/ledger", 97, "Round currency at the edge only", at: now - 95_000, checks: .failed, added: 41, removed: 57, review: .changesRequested, comments: 7),
         thread("sample-user/tidepool", 18, "Read pressure in hPa", state: .draft, at: now - 190_000, checks: .passed, added: 19, removed: 4)]
    }
    private static func thread(_ repo: String, _ number: Int, _ title: String, isPullRequest: Bool = true, state: ThreadState = .open, by author: String = "sample-user", at opened: Date,
                               checks: Phase? = nil, added: Int = 0, removed: Int = 0, tag: Tag? = nil, review: ReviewState = .none, comments: Int = 0) -> ThreadSummary {
        ThreadSummary(repo: repo, number: number, title: title, isPullRequest: isPullRequest, state: state, author: Person(login: author, avatar: nil), comments: comments, updated: opened,
                      checks: checks, opened: opened, additions: added, deletions: removed, tags: tag.map { [$0] } ?? [], review: review)
    }
}
