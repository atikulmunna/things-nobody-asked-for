import Foundation

/// Repositories of one kind, with the pins and the name on your GitHub profile.
struct Repositories: Sendable { var nodes: [API.Node] = [], pins: [String] = [], login = "" }

/// Questions that one page asks and shows the answer to. The answers are worked out away from the main thread.
extension GitHubClient {
    nonisolated func parts(_ repo: String) -> [String: any Sendable] {
        let parts = repo.split(separator: "/", maxSplits: 1).map(String.init)
        return ["o": parts.first ?? "", "n": parts.last ?? ""]
    }
    nonisolated func opening(_ pins: [String]) async throws -> API.Opening {
        let (text, variables) = API.opening(pins)
        return try await query(text, variables)
    }
    /// All pages of a repository list, up to a thousand.
    nonisolated func repositories(_ kinds: [String]) async throws -> Repositories {
        var all = Repositories(), cursor: String?
        for _ in 0..<10 {
            var variables: [String: any Sendable] = ["a": kinds]
            if let cursor { variables["c"] = cursor }
            let answer: API.Viewer = try await query(API.viewer, variables)
            all.nodes += answer.viewer.repositories.nodes
            all.login = answer.viewer.login
            all.pins = answer.viewer.pinnedItems.nodes.compactMap(\.nameWithOwner)
            let page = answer.viewer.repositories.pageInfo
            guard page.hasNextPage, let next = page.endCursor else { break }
            cursor = next
        }
        return all
    }
    /// An issue or pull request with at least so many of its newest comments, and all of its checks.
    nonisolated func thread(_ repo: String, _ number: Int, comments: Int = 0) async throws -> ThreadDetail {
        let answer: API.ThreadAnswer = try await query(API.thread, parts(repo).merging(["k": number]) { $1 })
        guard let found = answer.repository?.issueOrPullRequest else { throw GitHubError.server(404) }
        var earlier: [API.FullThread.Comment] = [], before = found.comments.previous
        while let cursor = before, found.comments.nodes.count + earlier.count < comments {
            let answer: API.EarlierAnswer = try await query(API.earlier, parts(repo).merging(["k": number, "c": cursor]) { $1 })
            guard let page = answer.repository?.issueOrPullRequest?.comments else { break }
            earlier = page.nodes + earlier; before = page.previous
        }
        // Every one of them counts: a merge asks first when a check has failed.
        var checks: [API.FullThread.Context] = [], after = found.contexts?.next
        while let cursor = after, let head = found.headRefOid {
            let answer: API.ChecksAnswer = try await query(API.moreChecks, parts(repo).merging(["h": head, "c": cursor]) { $1 })
            guard let page = answer.repository?.object?.statusCheckRollup?.contexts else { break }
            checks += page.nodes; after = page.next
        }
        guard var thread = answer.repository?.model(repo: repo, earlier: earlier, checks: checks) else { throw GitHubError.server(404) }
        thread.hasEarlierComments = before != nil
        return thread
    }
    nonisolated func files(_ repo: String, _ number: Int) async throws -> [FileChange] {
        let files: [API.File] = try await get("repos/\(repo)/pulls/\(number)/files?per_page=100")
        return files.map(\.model)
    }
    nonisolated func commit(_ repo: String, _ sha: String) async throws -> API.FullCommit { try await get("repos/\(repo)/commits/\(Self.escape(sha))") }
    nonisolated func pulls(_ repo: String, open: Bool, count: Int = 0) async throws -> Listing<ThreadSummary> {
        try await list(count, parts(repo).merging(["s": open ? ["OPEN"] : ["MERGED", "CLOSED"]]) { $1 }, { $0.model }) { variables in
            let answer: API.Pulls = try await query(API.pulls, variables)
            return answer.repository?.pullRequests
        }
    }
    nonisolated func issues(_ repo: String, open: Bool, count: Int = 0) async throws -> Listing<ThreadSummary> {
        try await list(count, parts(repo).merging(["s": [open ? "OPEN" : "CLOSED"]]) { $1 }, { $0.model }) { variables in
            let answer: API.Issues = try await query(API.issues, variables)
            return answer.repository?.issues
        }
    }
    /// Asks for one page after another until there are enough.
    private nonisolated func list<Answer: Decodable & Sendable, Item: Identifiable & Sendable>(_ count: Int, _ variables: [String: any Sendable], _ model: (Answer) -> Item?,
                                                                                              _ ask: ([String: any Sendable]) async throws -> API.Nodes<Answer>?) async throws -> Listing<Item> {
        var list = Listing<Item>(), variables = variables, next: String?
        repeat {
            guard let page = try await ask(variables) else { throw GitHubError.server(404) }
            list.add(page.nodes.compactMap(model), total: page.totalCount)
            next = page.next
            variables["c"] = next
        } while next != nil && list.count < count
        list.hasMore = next != nil
        return list
    }
    /// Fifty notifications: the unread ones, or a page of all of them.
    nonisolated func notifications(all page: Int? = nil) async throws -> [InboxItem] {
        let threads: [API.Thread] = try await get("notifications?per_page=50" + (page.map { "&all=true&page=\($0)" } ?? ""))
        return threads.map(\.model)
    }
    nonisolated func runs(_ repo: String, count: Int = 0) async throws -> Listing<Run> {
        var list = Listing<Run>(), page = 1
        repeat {
            let answer: API.Runs = try await get("repos/\(repo)/actions/runs?per_page=40" + (page == 1 ? "" : "&page=\(page)"))
            list.add(answer.workflowRuns.map { $0.model() }, total: answer.totalCount)
            list.hasMore = answer.workflowRuns.count == 40 && list.count < answer.totalCount ?? .max
            page += 1
        } while list.hasMore && list.count < count
        return list
    }
    /// All jobs of a run. A big matrix has hundreds, and the one that failed may well be the last.
    nonisolated func jobs(_ repo: String, _ run: Int) async throws -> [Job] {
        var list = Listing<Job>()
        for page in 1...10 {
            let answer: API.Jobs = try await get("repos/\(repo)/actions/runs/\(run)/jobs?per_page=100" + (page == 1 ? "" : "&page=\(page)"))
            list.add(answer.jobs.map(\.model), total: nil)
            if answer.jobs.count < 100 { break }
        }
        return list.items
    }
    nonisolated func run(_ repo: String, _ id: Int) async throws -> Run {
        async let run: API.WorkflowRun = get("repos/\(repo)/actions/runs/\(id)")
        async let jobs = jobs(repo, id)
        async let files: API.Artifacts = get("repos/\(repo)/actions/runs/\(id)/artifacts?per_page=100")
        let found = try await run
        // A run is worth showing without its files.
        return found.model(jobs: try await jobs, artifacts: (try? await files.models) ?? [], typical: found.phase.isActive ? await usualLength(repo, found.workflowId) : nil)
    }
    nonisolated func log(_ repo: String, of job: Job) async throws -> JobLog {
        let lines = LogText.parse(try await log(repo, job: job.id))
        return JobLog(lines: lines, parts: LogText.parts(lines, of: job.steps))
    }
    nonisolated func readme(_ repo: String, ref: String = "HEAD") async throws -> String {
        do { return String(decoding: try await raw("repos/\(repo)/readme" + (ref == "HEAD" ? "" : "?ref=\(Self.escape(ref))")), as: UTF8.self) }
        catch GitHubError.server(404) { throw GitHubError.refused("There is no readme here. The files are under Code.") }
    }
    nonisolated func branches(_ repo: String, search: String? = nil) async throws -> Branches {
        let answer: API.BranchAnswer = try await query(API.branches, search.map { parts(repo).merging(["q": $0]) { $1 } } ?? parts(repo))
        guard let found = answer.model(searched: search != nil) else { throw GitHubError.server(404) }
        return found
    }
    /// Where a link's branch ends and its path begins. An empty path means the link names only a branch.
    nonisolated func place(_ repo: String, _ path: String, ref: String, main: String?) async throws -> (ref: String, path: String) {
        guard ref != "HEAD", ref != main, !(ref.count == 40 && ref.allSatisfy(\.isHexDigit)), let next = path.split(separator: "/").first else { return (ref, path) }
        let refs: [API.GitRef] = (try? await get("repos/\(repo)/git/matching-refs/heads/\(Self.escape("\(ref)/\(next)"))?per_page=100")) ?? []
        return API.split("\(ref)/\(path)", branches: refs.map { String($0.ref.dropFirst("refs/heads/".count)) }) ?? (ref, path)
    }
    nonisolated func folder(_ repo: String, _ path: String, ref: String = "HEAD") async throws -> [API.Entry] {
        let entries: [API.Entry] = try await get(Self.contents(repo, path, ref))
        return entries.sorted { ($0.isFolder ? 0 : 1, $0.name.lowercased()) < ($1.isFolder ? 0 : 1, $1.name.lowercased()) }
    }
    nonisolated func file(_ repo: String, _ path: String, ref: String = "HEAD") async throws -> Data { try await raw(Self.contents(repo, path, ref)) }
    nonisolated func code(_ repo: String, _ path: String, ref: String) async throws -> CodeFile { CodeFile(try await file(repo, path, ref: ref), path: path) }
    private static func contents(_ repo: String, _ path: String, _ ref: String) -> String {
        "repos/\(repo)/contents/\(escape(path.split(separator: "/").filter { $0 != "." }.joined(separator: "/")))" + (ref == "HEAD" ? "" : "?ref=\(escape(ref))")
    }
    nonisolated func about(_ repo: String) async throws -> About {
        let answer: API.AboutAnswer = try await query(API.about, parts(repo))
        guard let about = answer.model else { throw GitHubError.server(404) }
        return about
    }
    nonisolated func releases(_ repo: String, count: Int = 0) async throws -> Listing<ReleaseSummary> {
        try await list(count, parts(repo), { $0.model }) { variables in
            let answer: API.Releases = try await query(API.releases, variables)
            return answer.repository?.releases
        }
    }
    nonisolated func releaseNumber(_ repo: String, tag: String) async throws -> Int {
        let found: API.Numbered = try await get("repos/\(repo)/releases/tags/\(Self.escape(tag))")
        return found.id
    }
    nonisolated func release(_ repo: String, _ id: Int) async throws -> API.Release { try await get("repos/\(repo)/releases/\(id)") }
    static func escape(_ path: String) -> String {
        path.split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) ?? "" }.joined(separator: "/")
    }
}
