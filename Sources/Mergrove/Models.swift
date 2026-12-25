import Foundation

enum Phase: Equatable, Sendable {
    case waiting, running, passed, failed, skipped, cancelled, blocked

    var isActive: Bool { self == .waiting || self == .running }

    init(status: String, conclusion: String?) {
        switch (status, conclusion) {
        case ("completed", "success"), ("completed", "neutral"): self = .passed
        case ("completed", "failure"), ("completed", "timed_out"), ("completed", "startup_failure"): self = .failed
        case ("completed", "action_required"), ("waiting", _): self = .blocked
        case ("completed", "skipped"): self = .skipped
        case ("completed", _): self = .cancelled
        case ("in_progress", _): self = .running
        default: self = .waiting
        }
    }

    /// GitHub's one-word summary of all checks on a commit.
    init(rollup: String) {
        self = switch rollup {
        case "SUCCESS": .passed
        case "FAILURE", "ERROR": .failed
        default: .running
        }
    }
}

struct Step: Identifiable, Equatable, Sendable {
    let id: Int
    let name: String
    var phase: Phase
    var started: Date?
    var finished: Date?
}

struct Job: Identifiable, Equatable, Sendable {
    let id: Int
    let name: String
    var phase: Phase
    var steps: [Step]
    var started: Date?
    var finished: Date?

    var currentStep: Step? { steps.first { $0.phase == .running } }
    var failedStep: Step? { steps.first { $0.phase == .failed } }
    /// GitHub shares a log once the job has finished.
    var hasLog: Bool { !phase.isActive && phase != .skipped }

    /// Share of the job's steps behind it.
    var progress: Double {
        switch phase {
        case .passed, .skipped, .failed, .cancelled: return 1
        case .waiting, .blocked: return 0
        case .running:
            guard !steps.isEmpty else { return 0.05 }
            return max(0.05, Double(steps.count { !$0.phase.isActive }) / Double(steps.count))
        }
    }
}

struct Run: Identifiable, Equatable, Sendable {
    let id: Int
    let workflow: String
    let number: Int
    let branch: String
    var phase: Phase
    var started: Date
    var finished: Date?
    var title: String?
    var jobs: [Job] = []
    var artifacts: [Artifact] = []
    /// Median length of this workflow's recent successful runs.
    var typical: TimeInterval?

    func elapsed(at now: Date) -> TimeInterval { max(0, (finished ?? now).timeIntervalSince(started)) }

    var count: String? {
        if jobs.count > 1 { return "\(jobs.count { !$0.phase.isActive }) of \(jobs.count) jobs" }
        guard let steps = jobs.first?.steps, !steps.isEmpty else { return nil }
        return "\(steps.count { !$0.phase.isActive }) of \(steps.count) steps"
    }

    /// The step, or failing that the job, that broke.
    var culprit: String? { jobs.first { $0.phase == .failed }.map { $0.failedStep?.name ?? $0.name } }
}

struct Repo: Identifiable, Equatable, Sendable {
    let id: String
    var about: String?
    var language: String?
    var isPrivate = false
    /// Whether you may merge and run things here.
    var canWrite = false
    /// Whether you may decide who else has access.
    var canManage = false
    var pushed: Date?
    /// What this was forked from.
    var parent: String?
    var commit: String?
    var defaultBranch: String?
    var pullRequests = 0
    var issues = 0
    var stars = 0
    var run: Run?
    /// False until the first answer about workflow runs, so a pin doesn't claim there are none.
    var checked = false

    var name: String { id.repoName }
    var owner: String { id.split(separator: "/").first.map(String.init) ?? "" }
    var ownerPicture: URL?
    var ownerIsOrganization = false
}

extension String {
    /// "northwind/atlas-api" to "atlas-api".
    var repoName: String { split(separator: "/").last.map(String.init) ?? self }
}

// MARK: - Issues and pull requests

enum ThreadState: Equatable, Sendable {
    case open, draft, merged, closed

    init(_ state: String, isDraft: Bool?) {
        self = switch state {
        case "MERGED": .merged
        case "CLOSED": .closed
        default: isDraft == true ? .draft : .open
        }
    }
    var word: String { switch self { case .open: "Open"; case .draft: "Draft"; case .merged: "Merged"; case .closed: "Closed" } }
}

struct Person: Equatable, Sendable {
    let login: String
    let avatar: URL?
    /// The profile on the web. Apps have theirs somewhere else.
    var page: URL? { URL(string: "https://github.com/" + (login.hasSuffix("[bot]") ? "apps/\(login.dropLast(5))" : login)) }
}

/// An issue or pull request as a row in a list.
struct ThreadSummary: Identifiable, Equatable, Sendable {
    let repo: String, number: Int, title: String
    let isPullRequest: Bool
    let state: ThreadState
    let author: Person?
    let comments: Int
    let updated: Date
    let checks: Phase?
    var opened = Date.distantPast
    var additions = 0, deletions = 0
    var tags: [Tag] = []
    var review = ReviewState.none
    var id: String { "\(repo)#\(number)" }
}

struct Check: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let workflow: String?
    let phase: Phase
    let length: TimeInterval?
    let run: Int?
    let url: URL?
}

struct Remark: Identifiable, Equatable, Sendable {
    enum Verdict: Equatable, Sendable { case approved, changesRequested }
    let id: String
    let author: Person?
    let date: Date
    let body: String
    var verdict: Verdict?
    /// For comments on a line of code: the file and the lines around it.
    var path: String?
    var hunk: String?
    var replies: [Remark] = []
    var hiddenReplies = 0
    var resolved = false
}

struct ThreadDetail: Equatable, Sendable {
    let repo: String, number: Int, title: String, body: String
    let isPullRequest: Bool
    let state: ThreadState
    let author: Person?
    let created: Date
    var tags: [Tag] = []
    var assignees: [Person] = [], people: [Person] = [], reviewers: [Reviewer] = []
    /// Everyone who took part, which can be more than `people` lists.
    var peopleCount = 0
    var milestone: String?
    var linked: [LinkedThread] = []
    var review = ReviewState.none
    var commits: [Commit] = [], commitCount = 0
    var events: [Event] = []
    var base = "", head = ""
    var additions = 0, deletions = 0, files = 0
    var conflicts = false
    var headCommit = ""
    /// GitHub's word for whether it would merge: CLEAN, BLOCKED, DIRTY and so on.
    var mergeStatus = ""
    var mergeMethods: [MergeMethod] = []
    var canMerge = false, canClose = false, canReopen = false
    var isOpen: Bool { state == .open || state == .draft }
    var mergeProblem: String? {
        guard isOpen else { return nil }
        if state == .draft { return "Still a draft" }
        return switch mergeStatus {
        case "DIRTY": "Conflicts with \(base)"
        case "BLOCKED": "\(base) needs reviews or checks first"
        case "BEHIND": "Out of date with \(base)"
        case "UNKNOWN": "Checking for conflicts"
        default: nil
        }
    }
    var remarks: [Remark] = []
    var entries: [Entry] { (remarks.map(Entry.remark) + events.map(Entry.event)).sorted { $0.date < $1.date } }
    var checks: [Check] = []
    var commentCount = 0, shownComments = 0, hasEarlierComments = false
    /// What is left out of a very long conversation, in words.
    var hidden: String?
}

struct DiffLine: Equatable, Sendable {
    enum Kind: Sendable { case same, added, removed, hunk }
    let kind: Kind
    let old: Int?, new: Int?
    let text: String
    var paint: [Paint] = []

    static func parse(_ patch: String, path: String) -> [DiffLine] { Syntax.paint(parse(patch), path: path) }
    static func parse(_ patch: String) -> [DiffLine] {
        var old = 0, new = 0, lines: [DiffLine] = []
        for raw in patch.split(separator: "\n", omittingEmptySubsequences: false) {
            if raw.hasPrefix("@@") {
                // "@@ -12,7 +12,9 @@ func name" gives the line numbers that follow.
                let parts = raw.split(separator: " ")
                func start(_ i: Int) -> Int { parts.count > i ? Int(parts[i].dropFirst().split(separator: ",").first ?? "") ?? 0 : 0 }
                old = start(1); new = start(2)
                lines.append(DiffLine(kind: .hunk, old: nil, new: nil, text: parts.dropFirst(4).joined(separator: " ")))
            } else if raw.hasPrefix("+") {
                lines.append(DiffLine(kind: .added, old: nil, new: new, text: String(raw.dropFirst()))); new += 1
            } else if raw.hasPrefix("-") {
                lines.append(DiffLine(kind: .removed, old: old, new: nil, text: String(raw.dropFirst()))); old += 1
            } else if !raw.hasPrefix("\\") {
                lines.append(DiffLine(kind: .same, old: old, new: new, text: String(raw.dropFirst()))); old += 1; new += 1
            }
        }
        return lines
    }
}

struct FileChange: Identifiable, Equatable, Sendable {
    let id: String
    let previous: String?
    let additions: Int, deletions: Int
    /// Empty when GitHub leaves the difference out: binary files and very large changes.
    let lines: [DiffLine]
}

struct InboxItem: Identifiable, Equatable, Sendable {
    let id: String
    let isPullRequest: Bool
    let title: String
    let repo: String
    let reason: String
    let date: Date
    let target: Route
    /// Someone waits for you, or something needs fixing.
    var isUpToYou = false
    var isRead = false
}

// MARK: - Places in the app

enum RepoTab: Hashable, Sendable { case readme, pulls, issues, runs, code, releases, people }

enum ThreadPart: Hashable, Sendable { case talk, commits, changes, checks }

enum Route: Hashable, Sendable {
    /// At a branch or commit; "HEAD" is the default branch.
    case repo(String, RepoTab = .readme, ref: String = "HEAD")
    case thread(String, Int, ThreadPart = .talk)
    case run(String, Int)
    case commit(String, String)
    case release(String, Int)
    /// What one person did there.
    case contributor(String, String)
    /// A file at a branch or commit; "HEAD" is the default branch.
    case file(String, String, ref: String = "HEAD")

    /// The same place on the web, for the "Open on GitHub" button.
    var repo: String {
        switch self { case .repo(let repo, _, _), .thread(let repo, _, _), .run(let repo, _), .commit(let repo, _), .release(let repo, _), .contributor(let repo, _), .file(let repo, _, _): repo }
    }
    var web: URL {
        let path = switch self {
        case .repo(let repo, let tab, let ref):
            repo + (tab == .pulls ? "/pulls" : tab == .issues ? "/issues" : tab == .runs ? "/actions" : tab == .releases ? "/releases" : tab == .people ? "/graphs/contributors" : ref == "HEAD" ? "" : "/tree/\(GitHubClient.escape(ref))")
        case .thread(let repo, let number, _): "\(repo)/issues/\(number)"
        case .run(let repo, let id): "\(repo)/actions/runs/\(id)"
        case .commit(let repo, let sha): "\(repo)/commit/\(sha)"
        case .release(let repo, _): "\(repo)/releases"
        case .contributor(let repo, let login): "\(repo)/commits?author=\(GitHubClient.escape(login))"
        case .file(let repo, let path, let ref): "\(repo)/blob/\(GitHubClient.escape(ref))/\(GitHubClient.escape(path))"
        }
        return URL(string: "https://github.com/\(path)") ?? URL(string: "https://github.com")!
    }

    /// Recognises links to things the app can show, so they open here instead of in a browser.
    init?(link: URL) {
        guard link.scheme == "https", let host = link.host(), host == "github.com" || host == "www.github.com" else { return nil }
        let parts = link.pathComponents.filter { $0 != "/" }
        let notOwners: Set = ["about", "apps", "collections", "enterprise", "explore", "features", "login", "marketplace",
                              "notifications", "orgs", "pricing", "search", "settings", "sponsors", "topics", "users"]
        guard parts.count >= 2, !notOwners.contains(parts[0]) else { return nil }
        let repo = "\(parts[0])/\(parts[1])"
        switch parts.count > 2 ? parts[2] : "" {
        case "": self = .repo(repo)
        case "pulls": self = .repo(repo, .pulls)
        case "issues" where parts.count == 3: self = .repo(repo, .issues)
        case "pull", "issues":
            guard parts.count > 3, let number = Int(parts[3]) else { return nil }
            let part = parts.count > 4 ? parts[4] : ""
            if part == "commits", parts.count > 5 { self = .commit(repo, parts[5]); return }
            self = .thread(repo, number, part == "files" || part == "changes" ? .changes : part == "checks" ? .checks : part == "commits" ? .commits : .talk)
        case "releases" where parts.count == 3: self = .repo(repo, .releases)
        case "graphs" where parts.count > 3 && parts[3] == "contributors": self = .repo(repo, .people)
        case "commit" where parts.count > 3: self = .commit(repo, parts[3])
        case "commits":
            guard let author = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "author" })?.value?.nonEmpty else { return nil }
            self = .contributor(repo, author)
        case "actions":
            if parts.count > 4, parts[3] == "runs", let id = Int(parts[4]) { self = .run(repo, id) } else { self = .repo(repo, .runs) }
        case "blob" where parts.count > 4: self = .file(repo, parts[4...].joined(separator: "/"), ref: parts[3])
        case "tree" where parts.count == 4: self = .repo(repo, .readme, ref: parts[3])
        // The rest is a folder, or more of the branch's name. `Store.place` finds out.
        case "tree" where parts.count > 4: self = .file(repo, parts[4...].joined(separator: "/"), ref: parts[3])
        case "tree": self = .repo(repo, .code)
        default: return nil
        }
    }
}

enum Format {
    static func duration(_ t: TimeInterval) -> String {
        let s = Int(t.rounded())
        if s < 60 { return "\(s)s" }
        return s < 3600 ? "\(s / 60)m \(s % 60)s" : "\(s / 3600)h \(s % 3600 / 60)m"
    }

    static func remaining(_ run: Run, at now: Date) -> String {
        guard let typical = run.typical else { return "\(duration(run.elapsed(at: now))) so far" }
        let left = typical - run.elapsed(at: now)
        if left < -max(10, typical * 0.15) { return "Slower than usual" }
        if left < 8 { return "Almost done" }
        if left <= 50 { return "\(Int((left / 10).rounded(.up)) * 10) sec left" }
        return "\(max(1, Int((left / 60).rounded()))) min left"
    }

    static func ago(_ date: Date, from now: Date = .now) -> String {
        let s = now.timeIntervalSince(date)
        if s < 60 { return "just now" }
        if s < 3600 { return "\(Int(s / 60)) min ago" }
        if s < 86400 { return "\(Int(s / 3600)) hr ago" }
        let days = Int(s / 86400)
        if days == 1 { return "yesterday" }
        if days < 45 { return "\(days) days ago" }
        return days < 700 ? "\(Int((Double(days) / 30.4).rounded())) months ago" : "\(days / 365) years ago"
    }
}

/// A job's log without the timestamps, colour codes and group markers meant for GitHub's own page.
/// What a job printed, all of it or one step's part.
struct JobLog: Equatable, Sendable {
    let lines: [LogText.Line]
    var parts: [Int: Range<Int>] = [:]
    func lines(of step: Int?) -> [LogText.Line] { step.flatMap { parts[$0] }.map { Array(lines[$0]) } ?? lines }
}

enum LogText {
    struct Line: Equatable, Sendable {
        let text: String, isError: Bool, isHeading: Bool
        /// The second it was written in, as in 20261224101530. Zero when the log doesn't say.
        var written = 0
        /// Most steps begin with one of these.
        fileprivate var opensStep: Bool {
            isHeading ? text.hasPrefix("Run ") || text.hasPrefix("Checking docker version")
                : ["Post job cleanup.", "Cleaning up orphan processes", "Evaluate and set ", "Print service container logs", "Stop and remove container"].contains { text.hasPrefix($0) }
        }
    }

    static func parse(_ raw: String) -> [Line] {
        var written = 0
        return raw.replacing(/\u{1B}\[[0-9;?]*[A-Za-z]/, with: "").split(whereSeparator: \.isNewline).compactMap { line in
            var text = line.drop { $0 == "\u{FEFF}" }
            if let stamp = text.prefixMatch(of: /\d{4}-\d\d-\d\dT[\d:.]+Z ?/) {
                written = text.utf8.prefix(19).reduce(0) { (48...57).contains($1) ? $0 * 10 + Int($1 - 48) : $0 }
                text = text[stamp.range.upperBound...]
            }
            if text.hasPrefix("##[endgroup]") { return nil }
            for (mark, error, heading) in [("##[error]", true, false), ("##[group]", false, true), ("##[section]", false, true),
                                           ("##[warning]", false, false), ("[command]", false, false)] where text.hasPrefix(mark) {
                return Line(text: String(text.dropFirst(mark.count)), isError: error, isHeading: heading, written: written)
            }
            return Line(text: String(text), isError: false, isHeading: false, written: written)
        }
    }

    /// Which lines belong to which step. GitHub sends the log of a job in one piece and tells only the second in which a step began,
    /// so the line that looks like a beginning decides, if there is one around that time.
    static func parts(_ lines: [Line], of steps: [Step]) -> [Int: Range<Int>] {
        guard lines.contains(where: { $0.written > 0 }) else { return [:] }
        var clock = Calendar(identifier: .gregorian); clock.timeZone = .gmt
        func second(_ date: Date) -> Int {
            let now = clock.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            return [now.month, now.day, now.hour, now.minute, now.second].reduce(now.year ?? 0) { $0 * 100 + ($1 ?? 0) }
        }
        var starts: [(step: Int, line: Int)] = [], next = 0
        for step in steps where step.phase != .skipped {
            guard let began = step.started else { continue }
            var start = 0
            if !starts.isEmpty {
                let first = lines[next...].firstIndex { $0.written >= second(began) } ?? lines.count, soon = second(began + 2)
                start = lines[first...].prefix { $0.written < soon }.firstIndex(where: \.opensStep) ?? first
            }
            starts.append((step.id, start))
            next = min(start + 1, lines.count)
        }
        return Dictionary(uniqueKeysWithValues: starts.enumerated().map { i, part in (part.step, part.line..<(i + 1 < starts.count ? starts[i + 1].line : lines.count)) })
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
    func trimmingSuffix(_ end: String) -> String { hasSuffix(end) ? String(dropLast(end.count)) : self }
}
