import Foundation

/// What the sample shows when something is opened. `Loaded` asks here with the same keys it keeps answers under.
enum DemoPages {
    /// Workflows that were going when the sample was first shown move on from there.
    private static let began = Date.now

    static func page(_ key: String, live: Run?, now: Date = .now) -> (any Sendable)? {
        let parts = key.split(separator: "/", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        if key == "year" { return DemoFeed.year(now) }
        if key == "activity" { return DemoFeed.deeds(now) }
        if key == "hours" { return DemoFeed.hours }
        guard parts.count > 2 else { return nil }
        let repo = "\(parts[1])/\(parts[2])", rest = parts.count > 3 ? parts[3] : ""
        // Files and folders are the same on every branch.
        let place = rest.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).map(String.init), path = place.count > 1 ? place[1] : ""
        switch parts[0] {
        case "readme": return readme(repo)
        case "part": return DemoFeed.part(repo, now)
        case "pulls", "issues":
            let open = rest == "true"
            return listing(DemoFeed.threads.filter { $0.repo == repo && $0.isPullRequest == (parts[0] == "pulls") && ($0.state == .open || $0.state == .draft) == open }.map { $0.summary(now) })
        case "runs": return listing(runs(repo, live: live))
        case "run": return Int(rest).flatMap { id in runs(repo, live: live).first { $0.id == id } }
        case "log": return Int(rest).flatMap { log(repo, job: $0, live: live) }
        case "thread": return Int(rest).flatMap { DemoFeed.thread(repo, $0) }.map { detail($0, now) }
        case "files": return changes["\(repo)#\(rest)"].map(files)
        case "commit": return commit(repo, rest, now)
        case "release": return releases["\(repo)/\(rest)"].map { API.Release(name: $0.name, tagName: $0.tag, body: $0.text, publishedAt: now - 90_000, author: nil) }
        case "place": return (ref: place[0], path: path)
        case "folder": return folder(repo, path)
        case "file": return sources(repo)[path].flatMap(\.self).map { CodeFile(Data($0.utf8), path: path) }
        default: return nil
        }
    }
    static func branches(_ repo: String, now: Date = .now) -> Branches {
        let open = DemoFeed.threads.filter { $0.repo == repo && $0.isPullRequest && ($0.state == .open || $0.state == .draft) }.map { Branch(name: $0.branch, updated: now - $0.opened / 2) }
        return Branches(main: "main", found: [Branch(name: "main", updated: now - 90)] + open, total: open.count + 1)
    }
    private static func listing<Item>(_ items: [Item]) -> Listing<Item> {
        var list = Listing<Item>()
        list.add(items, total: items.count)
        return list
    }

    // MARK: Workflows

    /// The latest run, and before it one for every pull request and every merge.
    static func runs(_ repo: String, live: Run?) -> [Run] {
        guard let workflow = DemoFeed.workflow(repo) else { return [] }
        var all = live.map { [$0] } ?? []
        let latest = live?.id ?? 200
        for (i, t) in DemoFeed.threads.filter({ $0.repo == repo && $0.isPullRequest }).enumerated() {
            let id = latest - 3 * (i + 1), start = t.checks == .running ? began - 21 : began - max(t.opened * 0.8, 3_000 + Double(i) * 2_000)
            // No two runs take exactly as long.
            let plan = workflow.plan.map { job in (name: job.name, needs: job.needs, steps: job.steps.map { ($0.0, ($0.1 * (0.85 + Double(id * id % 97) / 280)).rounded()) }) }
            if t.state == .merged, t.title != live?.title {
                all.append(DemoRun(id: id + 1, workflow: workflow.name, plan: plan, start: start + 1_500, title: t.title).run(at: .now))
            }
            all.append(DemoRun(id: id, workflow: workflow.name, plan: plan, start: start, failing: t.checks == .failed ? breaking(workflow.plan) : nil, title: t.title, branch: t.branch).run(at: .now))
        }
        return all.sorted { $0.started > $1.started }
    }
    /// The step that fails when something does.
    private static func breaking(_ plan: [DemoRun.Plan]) -> String { plan.flatMap(\.steps).map(\.0).first { $0 == "Integration tests" || $0 == "Browser tests" } ?? "Build pages" }

    private static func log(_ repo: String, job id: Int, live: Run?) -> [LogText.Line]? {
        guard let job = runs(repo, live: live).first(where: { $0.id == id / 100 })?.jobs.first(where: { $0.id == id }) else { return nil }
        let language = DemoFeed.repos(.now).first { $0.id == repo }?.language ?? ""
        var text = "Current runner version: '2.331.0'\n##[group]Operating system\nmacOS 26.2 (25C56), arm64\nImage: macos-26, version 20261215.0114\n##[endgroup]\n"
        for step in job.steps where step.phase != .skipped { text += DemoLogs.step(step.name, language, repo: repo, failed: step.phase == .failed) + "\n" }
        if job.failedStep != nil { text += "##[error]Process completed with exit code 1.\n" }
        return LogText.parse(text + "Cleaning up orphan processes")
    }

    // MARK: Conversations

    /// A code comment with the lines it is about.
    private typealias Note = (who: String, path: String, hunk: String, text: String, reply: (who: String, text: String)?)
    private static let notes: [String: Note] = [
        "northwind/storefront#1288": ("kofi-asantey", "src/checkout/submit.ts", """
            @@ -41 +41 @@ export async function submit(form: Form) {
               const cart = await loadCart()
            -  if (!cart) return
            +  if (!cart.items.length) return showEmptyCart()
            """, "An empty cart and a missing one are different things. Is there always a cart by now?", ("mira-lindqvist", "Yes, `loadCart` makes one if there is none. I added a test for it.")),
        "northwind/ledger#97": ("tomasz-wrona", "Sources/Ledger/Refund.swift", """
            @@ -18 +18 @@ struct Refund {
                 func rest(of paid: Money) -> Money {
            -        (paid - amount.rounded()).rounded()
            +        paid - amount
                 }
            """, "Here it has to be `(paid - amount).rounded()`, or the last refund is one cent too small again.", ("robin-halvard", "You're right, that's the failing test. Will do.")),
        "northwind/atlas-api#431": ("kofi-asantey", "internal/tiles/cache.go", """
            @@ -31 +36 @@ func (c *Cache) Get(k Key) (Tile, bool) {
            +	r := c.region(k)
            +	r.mu.RLock()
            +	defer r.mu.RUnlock()
            """, "Could `region` make the map entry when it's missing? Then nobody can forget it.", nil),
    ]
    private static let closes: [String: Int] = ["northwind/storefront#1288": 1240, "northwind/ledger#97": 88, "northwind/atlas-api#431": 402, "robin-halvard/tidepool#18": 13]
    private static let approvals = ["northwind/storefront#1288": "ines-roquette"]
    private static let milestones = ["northwind/storefront": "Winter sale", "northwind/ledger": "Year end", "northwind/atlas-api": "Atlas 3.5"]
    private static let commitTitles = [
        "northwind/storefront#1288": ["Add the new form next to the old pages", "Check addresses while typing", "Show what you pay on the Pay button", "Send an empty cart to its own page", "Move the focus to the first wrong field", "Test the form with the keyboard only"],
        "northwind/ledger#97": ["Keep amounts exact", "Round when they're shown or sent", "Test refunds of a part"],
        "northwind/atlas-api#431": ["Give every region its own cache", "Measure it with a cold cache", "Make the size a setting"],
        "robin-halvard/tidepool#18": ["Read pressure in hPa", "Show whether it's falling"],
    ]

    private static func commits(_ t: DemoThread, _ now: Date) -> [Commit] {
        let titles = commitTitles["\(t.repo)#\(t.number)"] ?? [t.title], author = DemoFeed.person(t.author)
        return titles.enumerated().map { i, title in
            Commit(id: sha("\(t.repo)#\(t.number) \(i)"), headline: title, author: author, name: t.author, date: now - t.opened * (1 - 0.06 * Double(i)), checks: i + 1 == titles.count ? t.checks : .passed)
        }
    }
    /// Forty digits that are the same every time.
    private static func sha(_ text: String) -> String {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325, out = ""
        for round in 0..<3 {
            for byte in "\(text) \(round)".utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01B3 }
            let digits = String(hash, radix: 16)
            out += String(repeating: "0", count: 16 - digits.count) + digits
        }
        return String(out.prefix(40))
    }

    private static func detail(_ t: DemoThread, _ now: Date) -> ThreadDetail {
        let id = "\(t.repo)#\(t.number)", author = DemoFeed.person(t.author), you = DemoFeed.person(DemoFeed.you), created = now - t.opened, note = notes[id]
        var out = ThreadDetail(repo: t.repo, number: t.number, title: t.title, body: t.text, isPullRequest: t.isPullRequest, state: t.state, author: author, created: created)
        func at(_ share: Double) -> Date { created + t.opened * share }

        out.tags = t.tags.map(DemoFeed.tag)
        out.milestone = t.state == .open ? milestones[t.repo] : nil
        out.assignees = t.isPullRequest ? [author] : t.number == 88 ? [you] : []
        var names = [t.author]
        for name in [note?.who, t.review == .needed || t.number == 88 ? DemoFeed.you : nil].compactMap(\.self) + t.talk.map(\.who) where !names.contains(name) { names.append(name) }
        out.people = names.map(DemoFeed.person); out.peopleCount = names.count
        out.canMerge = t.isPullRequest; out.canClose = true; out.canReopen = t.state == .closed
        out.commentCount = t.talk.count; out.shownComments = t.talk.count

        let issue = closes[id], fix = closes.first { $0.key.hasPrefix(t.repo + "#") && $0.value == t.number }?.key.split(separator: "#").last.flatMap { Int($0) }
        out.linked = [issue, fix].compactMap { $0.flatMap { DemoFeed.thread(t.repo, $0) } }
            .map { LinkedThread(repo: $0.repo, number: $0.number, title: $0.title, isPullRequest: $0.isPullRequest, state: $0.state) }

        // Whoever speaks first after the author has reviewed it.
        let approver = approvals[id] ?? (t.review == .approved ? t.talk.first { $0.who != t.author }?.who ?? (t.author == "mira-lindqvist" ? "tomasz-wrona" : "mira-lindqvist") : nil)
        let critic = t.review == .changesRequested ? t.talk.first { $0.who != t.author }?.who : nil
        if t.isPullRequest {
            let commits = commits(t, now), files = changes[id].map(files)
            out.commits = commits; out.commitCount = commits.count
            out.additions = t.added; out.deletions = t.removed; out.files = files?.count ?? max(1, (t.added + t.removed) / 40)
            out.base = "main"; out.head = t.branch; out.headCommit = commits.last?.id ?? ""; out.review = t.review
            out.mergeStatus = t.review == .needed || t.review == .changesRequested ? "BLOCKED" : t.checks == .failed ? "UNSTABLE" : "CLEAN"
            out.mergeMethods = [.squash, .merge, .rebase]
            var reviewers = [approver.map { Reviewer(person: DemoFeed.person($0), state: .approved) }, critic.map { Reviewer(person: DemoFeed.person($0), state: .changesRequested) }].compactMap(\.self)
            if let who = note?.who, !reviewers.contains(where: { $0.id == who }) { reviewers.append(Reviewer(person: DemoFeed.person(who), state: .commented)) }
            if t.review == .needed { reviewers.append(Reviewer(person: t.author == DemoFeed.you ? DemoFeed.person("mira-lindqvist") : you, state: .asked)) }
            out.reviewers = reviewers
            if let run = runs(t.repo, live: nil).first(where: { $0.title == t.title && $0.branch == t.branch }) {
                out.checks = run.jobs.map { job in
                    Check(id: "\(job.id)", name: job.name, workflow: run.workflow, phase: job.phase, length: job.finished.flatMap { end in job.started.map { end.timeIntervalSince($0) } }, run: run.id, url: nil)
                }
            }
            out.events.append(Event(id: "commits", actor: author, date: at(0.01), symbol: "smallcircle.filled.circle", words: [.plain(commits.count == 1 ? "added a commit" : "added \(commits.count) commits")], commits: commits))
            if t.review != .none, t.state == .open {
                out.events.append(Event(id: "asked", actor: author, date: at(0.02), symbol: "eye", words: [.plain("asked "), .strong(reviewers.map(\.person.login).formatted(.list(type: .and).locale(Locale(identifier: "en")))), .plain(" for a review")]))
            }
        }
        if !t.tags.isEmpty { out.events.append(Event(id: "tags", actor: author, date: at(0.03), symbol: "tag", words: [.plain(t.tags.count == 1 ? "added the label" : "added the labels")], tags: out.tags)) }
        if t.number == 88 { out.events.append(Event(id: "assigned", actor: author, date: at(0.9), symbol: "person", words: [.plain("assigned this to "), .strong(DemoFeed.you)])) }
        if let fix, let pull = DemoFeed.thread(t.repo, fix) {
            out.events.append(Event(id: "linked", actor: DemoFeed.person(pull.author), date: at(0.45), symbol: "link", words: [.plain("mentioned this in "), .strong("#\(fix)"), .plain(" \(pull.title)")], route: .thread(t.repo, fix)))
        }

        for (i, talk) in t.talk.enumerated() {
            out.remarks.append(Remark(id: "talk \(i)", author: DemoFeed.person(talk.who), date: at(0.3 + 0.6 * Double(i) / Double(t.talk.count)), body: talk.text,
                                      verdict: talk.who == approver && i == t.talk.firstIndex { $0.who == approver } ? .approved : talk.who == critic ? .changesRequested : nil))
        }
        if let approver, !t.talk.contains(where: { $0.who == approver }) { out.remarks.append(Remark(id: "approval", author: DemoFeed.person(approver), date: at(0.5), body: "", verdict: .approved)) }
        if let note {
            var remark = Remark(id: "note", author: DemoFeed.person(note.who), date: at(0.38), body: note.text, path: note.path, hunk: note.hunk)
            if let reply = note.reply { remark.replies = [Remark(id: "reply", author: DemoFeed.person(reply.who), date: at(0.42), body: reply.text)] }
            out.remarks.append(remark)
        }
        if t.state == .merged { out.events.append(Event(id: "merged", actor: author, date: at(0.95), symbol: "arrow.triangle.merge", words: [.plain("merged this into "), .code("main")], tone: .merged)) }
        if t.state == .closed { out.events.append(Event(id: "closed", actor: author, date: at(0.95), symbol: "xmark", words: [.plain("closed this")], tone: .bad)) }
        return out
    }

    private static func commit(_ repo: String, _ sha: String, _ now: Date) -> API.FullCommit? {
        for t in DemoFeed.threads where t.repo == repo && t.isPullRequest {
            let commits = commits(t, now)
            guard let i = commits.firstIndex(where: { $0.id == sha }), let files = changes["\(repo)#\(t.number)"] else { continue }
            let file = files[i % files.count], change = self.files([file])[0]
            return API.FullCommit(sha: sha, commit: .init(message: commits[i].headline, author: .init(name: t.author, date: commits[i].date)), author: API.Actor(login: t.author, avatarUrl: nil),
                                  stats: .init(additions: change.additions, deletions: change.deletions),
                                  files: [API.File(filename: file.path, previousFilename: nil, additions: change.additions, deletions: change.deletions, patch: file.patch)])
        }
        return nil
    }

    // MARK: Files

    static func files(_ changed: [(path: String, patch: String)]) -> [FileChange] {
        changed.map { path, patch in
            let lines = DiffLine.parse(patch, path: path)
            return FileChange(id: path, previous: nil, additions: lines.count { $0.kind == .added }, deletions: lines.count { $0.kind == .removed }, lines: lines)
        }
    }
    private static func folder(_ repo: String, _ path: String) -> [API.Entry] {
        let start = path.isEmpty ? "" : path + "/", all = sources(repo).keys.filter { $0.hasPrefix(start) }.map { $0.dropFirst(start.count).split(separator: "/").map(String.init) }
        let folders = Set(all.filter { $0.count > 1 }.map { $0[0] }), files = Set(all.filter { $0.count == 1 }.map { $0[0] })
        return folders.sorted { $0.lowercased() < $1.lowercased() }.map { API.Entry(name: $0, path: start + $0, type: "dir", size: nil) }
            + files.sorted { $0.lowercased() < $1.lowercased() }.map { API.Entry(name: $0, path: start + $0, type: "file", size: nil) }
    }
    static func readme(_ repo: String) -> String {
        if let text = DemoFiles.readmes[repo] { return text }
        let about = DemoFeed.repos(.now).first { $0.id == repo }
        let run = switch about?.language {
        case "Swift": "swift run"
        case "Go": "go run ."
        case "Rust": "cargo run --release"
        case "Python": "uv run \(repo.repoName)"
        case "TypeScript", "JavaScript", "CSS": "pnpm install\npnpm dev"
        case "Kotlin": "./gradlew installDebug"
        case "C++": "cmake -B build && cmake --build build"
        case "HCL": "terraform plan"
        default: "make"
        }
        return "# \(repo.repoName)\n\n\(about?.about ?? "").\n\n## Run it\n\n```sh\ngit clone https://github.com/\(repo).git\ncd \(repo.repoName)\n\(run)\n```\n\n## Help out\n\nFound something odd? Open an issue. Small pull requests are welcome too.\n\n## License\n\nMIT"
    }
    /// The files of a repository by path. Those without text only show up in the list.
    private static func sources(_ repo: String) -> [String: String?] {
        var files = DemoFiles.sources[repo] ?? [".gitignore": ".DS_Store\nbuild/\n"]
        files["README.md"] = readme(repo); files["LICENSE"] = "MIT License\n\nCopyright (c) 2026 the people of \(repo.repoName)\n"
        return files
    }
    private static let releases: [String: (name: String, tag: String, text: String)] = [
        "northwind/atlas-api/34": ("Atlas 3.4", "v3.4.0", """
            Faster maps, and routes that know about stairs.

            ## New

            - **Stairs and ramps**: walking routes can avoid stairs. Send `"avoid": ["stairs"]`.
            - **Sharper tiles** for screens with a high resolution, with `@2x` at the end of the address.
            - A health check at `/v2/health` for your load balancer.

            ## Fixed

            - Routes across the date line went the long way around (#389)
            - Tiles at the North Pole were empty (#392)

            ## Before you update

            Requests without a key now get a 401 instead of a 403.

            | | 3.3 | 3.4 |
            |---|---:|---:|
            | A tile | 58 ms | 41 ms |
            | A route through town | 130 ms | 95 ms |
            """),
    ]
}
