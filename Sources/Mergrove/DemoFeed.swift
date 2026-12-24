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
        [("Move checkout to the new form", "northwind/storefront", "Review requested", 400.0, true),
         ("Drop the old cart cookie", "northwind/storefront", "New reply", 5200, true),
         ("Tiles flicker when zooming quickly", "northwind/atlas-api", "Mentioned", 2900, false),
         ("Totals differ by one cent on refunds", "northwind/ledger", "Assigned to you", 7800, false)]
            .map { InboxItem(id: $0.0, isPullRequest: $0.4, title: $0.0, repo: $0.1, reason: $0.2, date: now - $0.3, target: .thread($0.1, 1), isUpToYou: $0.2 != "New reply" && $0.2 != "Mentioned") }
    }
}
