import Foundation

enum GitHubError: Error, Equatable {
    case noCLI, signedOut, loginEnded, offline, sample, limited(Date), server(Int)
    /// GitHub's own reason for turning a change down.
    case refused(String)
    /// The answer to a change got lost, so it may or may not have happened.
    case unsure
    /// Something came back, but not what was asked for. The sign-in page of a hotel's network does that too.
    case unreadable
    /// GitHub gave up on a question, usually because it took too long.
    case busy

    /// For an answer that isn't the one hoped for.
    init(status: Int?) { self = if let status, status >= 400 { .server(status) } else { .unreadable } }

    var message: String {
        switch self {
        case .noCLI: "GitHub's command line tool isn't installed.\nInstall it with: brew install gh"
        case .signedOut: "GitHub's command line tool isn't signed in.\nRun this in Terminal: gh auth login"
        case .loginEnded: "Your saved login no longer works. Sign in again."
        case .offline: "Can't reach GitHub"
        case .sample: "This is sample data, so there is nothing to open or change"
        case .refused(let reason): reason
        case .unsure: "GitHub's answer didn't arrive. Check whether it worked before trying again."
        case .unreadable: "GitHub's answer couldn't be read"
        case .busy: "GitHub is having trouble answering"
        case .server(403): "GitHub doesn't let your login see this"
        case .server(404): "GitHub can't find this, or your login can't see it"
        case .server(410): "GitHub has already deleted this"
        // Rounded up to the next minute, so it never names one that is already here.
        case .limited(let until): "GitHub's request limit is used up until \((until + 59).formatted(date: .omitted, time: .shortened))"
        case .server(let code): code >= 500 ? "GitHub is having trouble (error \(code))" : "GitHub answered with error \(code)"
        }
    }

    /// Whether the same question may well be answered later.
    var mayPass: Bool {
        switch self {
        case .offline, .limited, .unreadable, .busy: true
        case .server(let code): code >= 500
        default: false
        }
    }
    /// GitHub understood, and says no to this one thing. Nobody needs to hear that about an extra.
    var isRefusal: Bool { if case .server(let code) = self { code < 500 } else { false } }
    /// Seconds to wait after so many failures in a row, longer each time. Nil when asking again won't help.
    func pause(after failures: Int) -> Double? {
        if case .limited(let until) = self { return max(5, until.timeIntervalSinceNow) }
        return mayPass ? min(60, 5 * pow(2, Double(failures - 1))) : nil
    }
}

enum GitHubCLI {
    /// Asks `gh` for the login it already holds. The token is kept in memory and never written anywhere.
    static func token(_ path: String? = nil) async throws -> String {
        try await Task.detached {
            let places = path.map { [$0] } ?? ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
            guard let gh = places.first(where: FileManager.default.isExecutableFile) else { throw GitHubError.noCLI }
            let process = Process(), out = Pipe()
            process.executableURL = URL(filePath: gh)
            process.arguments = ["auth", "token", "--hostname", "github.com"]
            process.standardOutput = out
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let token = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard process.terminationStatus == 0, !token.isEmpty else { throw GitHubError.signedOut }
            return token
        }.value
    }
}

private struct Envelope<T: Decodable>: Decodable { let data: T? }
/// GraphQL sends status 200 even when it has no answer, and says why in here.
private struct Troubles: Decodable {
    struct Trouble: Decodable { let type: String?, message: String? }
    let errors: [Trouble]?
}

/// Talks to GitHub. It reads with GET requests and GraphQL queries, and writes only what `Change` lists.
actor GitHubClient {
    private let logins: Logins
    private let session: URLSession
    /// For job logs and files, which GitHub keeps on another host. Never carries the login.
    private let plain: URLSession
    private var cache: [String: (etag: String, body: Data)] = [:]
    private var typical: [Int: TimeInterval] = [:]
    /// What the login is allowed to do. Some kinds of logins don't say.
    private var scopes: Set<String>?
    /// Without this permission GitHub leaves private repositories out of your contributions, and doesn't mention it.
    var countsPrivateWork: Bool { scopes.map { !$0.isDisjoint(with: ["read:user", "user"]) } ?? true }

    init(token: String, config: URLSessionConfiguration = .ephemeral) { self.init(Logins(Login(token: token), source: .fixed), config: config) }
    init(_ logins: Logins, config: URLSessionConfiguration = .ephemeral) {
        self.logins = logins
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config, delegate: StayOnGitHub(), delegateQueue: nil)
        let other = URLSessionConfiguration.ephemeral
        other.protocolClasses = config.protocolClasses
        plain = URLSession(configuration: other)
    }

    func get<T: Decodable & Sendable>(_ path: String) async throws -> T {
        var request = try await self.request(path)
        // An unchanged answer comes back as 304, which doesn't count against the hourly limit.
        if let known = cache[path] { request.setValue(known.etag, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await send(request)
        if response.statusCode == 304, let known = cache[path] { return try Self.decode(known.body) }
        if let etag = response.value(forHTTPHeaderField: "ETag") {
            if cache.count > 200 { cache.removeAll() }
            cache[path] = (etag, data)
        }
        return try Self.decode(data)
    }
    /// For numbers that GitHub works out when somebody asks. Nil while it's still at it.
    func getWhenReady<T: Decodable & Sendable>(_ path: String) async throws -> [T]? {
        let (data, response) = try await send(try await request(path))
        // An empty repository has no answer at all.
        return response.statusCode == 202 ? nil : response.statusCode == 204 ? [] : try await Self.decodeAside(data)
    }

    func query<T: Decodable & Sendable>(_ text: String, _ variables: [String: any Sendable] = [:]) async throws -> T {
        precondition(!text.contains("mutation"), "Changes go through apply")
        var request = try await self.request("graphql")
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": text, "variables": variables])
        let (data, response) = try await send(request)
        // Part of an answer is fine: one repository that is gone shouldn't take the others with it.
        if let envelope: Envelope<T> = try? Self.decode(data), let value = envelope.data { return value }
        guard let trouble = (try? Self.decode(data) as Troubles)?.errors?.first else { throw GitHubError.unreadable }
        if let limit = Self.limit(response, saying: trouble.message) { throw limit }
        throw switch trouble.type {
        case "NOT_FOUND": GitHubError.server(404)
        case nil: GitHubError.busy
        default: GitHubError.refused("GitHub said no: \(trouble.message ?? "no reason given")")
        }
    }
    /// How long a workflow usually takes when it passes.
    func usualLength(_ id: String, _ workflow: Int) async -> TimeInterval? {
        if let known = typical[workflow] { return known }
        let answer: API.Runs? = try? await get("repos/\(id)/actions/workflows/\(workflow)/runs?status=success&per_page=10")
        let length = answer.flatMap { API.median($0.workflowRuns.map(\.length)) }
        typical[workflow] = length
        return length
    }
    /// When GitHub wants no more questions for a while: the hourly limit, or too many at once.
    private static func limit(_ response: HTTPURLResponse, saying message: String?) -> GitHubError? {
        func header(_ name: String) -> Double? { response.value(forHTTPHeaderField: name).flatMap(Double.init) }
        if let wait = header("Retry-After") { return .limited(.now + wait) }
        if header("X-RateLimit-Remaining") == 0, let reset = header("X-RateLimit-Reset") { return .limited(Date(timeIntervalSince1970: reset)) }
        // Without a time, GitHub asks for at least a minute.
        return response.statusCode == 429 || message?.localizedCaseInsensitiveContains("rate limit") == true ? .limited(.now + 60) : nil
    }

    /// Sends a change once. It is never repeated by itself: a comment sent twice is two comments.
    func apply(_ change: Change) async throws {
        let call = change.call
        var request = try await self.request(call.path)
        request.httpMethod = call.method
        if !call.body.isEmpty { request.httpBody = try JSONSerialization.data(withJSONObject: call.body) }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch let error as URLError where [.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed].contains(error.code) { throw GitHubError.offline }
        catch { throw GitHubError.unsure }
        guard let code = (response as? HTTPURLResponse)?.statusCode else { throw GitHubError.unsure }
        if (200..<300).contains(code) { return }
        if code == 401 { throw logins.ended }
        struct Refusal: Decodable { let message: String? }
        let reason = (try? JSONDecoder().decode(Refusal.self, from: data))?.message
        throw reason.map { GitHubError.refused("GitHub said no: \($0)") } ?? GitHubError.server(code)
    }

    /// A file's contents as they are.
    func raw(_ path: String) async throws -> Data {
        var request = try await self.request(path)
        request.setValue("application/vnd.github.raw+json", forHTTPHeaderField: "Accept")
        let data = try await send(request).0
        // Big files are often kept in Git LFS, and what comes back is a note saying where. Follow it.
        guard data.count < 1000, data.starts(with: Data("version https://git-lfs".utf8)), let entry: API.Stored = try? await get(path),
              let place = entry.downloadUrl, place.scheme == "https", place.host() == "media.githubusercontent.com",
              let (stored, answer) = try? await plain.data(from: place), (answer as? HTTPURLResponse)?.statusCode == 200 else { return data }
        return stored
    }

    func log(_ repo: String, job: Int) async throws -> String {
        let place = try await place("repos/\(repo)/actions/jobs/\(job)/logs")
        guard let (data, answer) = try? await plain.data(from: place) else { throw GitHubError.offline }
        guard let code = (answer as? HTTPURLResponse)?.statusCode, code == 200 else { throw GitHubError(status: (answer as? HTTPURLResponse)?.statusCode) }
        // The end of a log is where things went wrong, so that is the part to keep of a huge one.
        return String(decoding: data.suffix(3_000_000), as: UTF8.self)
    }

    /// Where a file of a run or a release can be fetched for the next few minutes, and what it is called.
    func link(to file: Artifact, in repo: String) async throws -> (link: URL, name: String?) {
        if file.isReleased { return (try await place("repos/\(repo)/releases/assets/\(file.id)", accept: "application/octet-stream"), Self.safeName(file.name)) }
        let link = try await place("repos/\(repo)/actions/artifacts/\(file.id)/zip")
        return (link, Self.fileName(link))
    }
    /// The name is part of the link: rscd=attachment; filename="report.zip"
    static func fileName(_ link: URL) -> String? {
        let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems
        guard let name = items?.first(where: { $0.name == "rscd" })?.value?.firstMatch(of: /filename="([^"]+)"/)?.1 else { return nil }
        return safeName(String(name))
    }
    private static func safeName(_ name: String) -> String? { String(name.replacing("/", with: "-").drop { $0 == "." }).nonEmpty }
    func download(_ link: URL, to place: URL, moved: @escaping @Sendable (Double) -> Void) async throws {
        let file: URL, answer: URLResponse
        do { (file, answer) = try await plain.download(from: link, delegate: Meter(moved)) }
        catch where Task.isCancelled { throw CancellationError() }
        catch { throw GitHubError.offline }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let code = (answer as? HTTPURLResponse)?.statusCode, code == 200 else { throw GitHubError(status: (answer as? HTTPURLResponse)?.statusCode) }
        try Self.keep(file, at: place)
    }
    /// Moves a finished file to the place you chose.
    static func keep(_ file: URL, at place: URL) throws {
        // Marked as downloaded, as a browser does, so macOS checks a program in it before running it.
        var marked = file, values = URLResourceValues()
        values.quarantineProperties = [kLSQuarantineAgentNameKey as String: "Mergrove", kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String]
        try? marked.setResourceValues(values)
        // The save panel has already asked about replacing a file with this name.
        if FileManager.default.fileExists(atPath: place.path) { try FileManager.default.removeItem(at: place) }
        try FileManager.default.moveItem(at: file, to: place)
    }

    /// GitHub answers with a link for what it keeps on another host. Only its own storage is followed.
    private func place(_ path: String, accept: String? = nil) async throws -> URL {
        var request = try await self.request(path)
        if let accept { request.setValue(accept, forHTTPHeaderField: "Accept") }
        let (_, response) = try await send(request)
        guard let place = response.value(forHTTPHeaderField: "Location").flatMap(URL.init), place.scheme == "https", let host = place.host(),
              host.hasSuffix(".blob.core.windows.net") || host.hasSuffix(".githubusercontent.com") else { throw GitHubError(status: response.statusCode) }
        return place
    }

    private func request(_ path: String) async throws -> URLRequest {
        let token = try await logins.token()
        var request = URLRequest(url: URL(string: "https://api.github.com/\(path)")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Mergrove", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// For reading only, so asking a second time with a new login does no harm.
    private func send(_ request: URLRequest, again: Bool = true) async throws -> (Data, HTTPURLResponse) {
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw GitHubError.offline }
        guard let http = response as? HTTPURLResponse else { throw GitHubError.offline }
        switch http.statusCode {
        case 200..<300, 302, 304:
            if let list = http.value(forHTTPHeaderField: "X-OAuth-Scopes") { scopes = Set(list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }) }
            return (data, http)
        case 401:
            guard again, let used = request.value(forHTTPHeaderField: "Authorization")?.dropFirst("Bearer ".count) else { throw logins.ended }
            let token = try await logins.renew(String(used))
            var request = request
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            return try await send(request, again: false)
        case 403, 429:
            throw Self.limit(http, saying: (try? Self.decode(data) as Troubles.Trouble)?.message) ?? GitHubError.server(http.statusCode)
        default: throw GitHubError(status: http.statusCode)
        }
    }

    /// For answers so large that the client would keep other questions waiting while it reads them.
    @concurrent nonisolated static func decodeAside<T: Decodable & Sendable>(_ data: Data) async throws -> T { try decode(data) }
    static func decode<T: Decodable>(_ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        do { return try decoder.decode(T.self, from: data) } catch { throw GitHubError.unreadable }
    }
}

/// Follows redirects only within GitHub's API, so the login never travels to another host.
private final class StayOnGitHub: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        request.url?.scheme == "https" && request.url?.host() == "api.github.com" ? request : nil
    }
}

/// Says how much of a download has arrived.
final class Meter: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let moved: @Sendable (Double) -> Void
    private var watch: NSKeyValueObservation?
    init(_ moved: @escaping @Sendable (Double) -> Void) { self.moved = moved }
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        watch = task.progress.observe(\.fractionCompleted) { [moved] progress, _ in moved(progress.fractionCompleted) }
    }
}

// MARK: - What GitHub sends back

enum API {
    struct Stored: Decodable, Sendable { let downloadUrl: URL? }
    struct Numbered: Decodable, Sendable { let id: Int }
    struct Runs: Decodable, Sendable { let workflowRuns: [WorkflowRun], totalCount: Int? }
    struct WorkflowRun: Decodable, Sendable {
        let id: Int, workflowId: Int, runNumber: Int
        let name: String?, headBranch: String?, conclusion: String?
        let displayTitle: String?
        let status: String
        let runStartedAt: Date?, createdAt: Date, updatedAt: Date

        var phase: Phase { Phase(status: status, conclusion: conclusion) }
        var started: Date { runStartedAt ?? createdAt }
        var length: TimeInterval { updatedAt.timeIntervalSince(started) }

        func model(jobs: [Job] = [], artifacts: [Artifact] = [], typical: TimeInterval? = nil) -> Run {
            Run(id: id, workflow: name ?? "Workflow", number: runNumber, branch: headBranch ?? "", phase: phase, started: started,
                finished: phase.isActive ? nil : updatedAt, title: displayTitle, jobs: jobs, artifacts: artifacts, typical: typical)
        }
    }
    struct Artifacts: Decodable, Sendable {
        struct File: Decodable, Sendable { let id: Int, name: String, sizeInBytes: Int, expired: Bool, createdAt: Date? }
        let artifacts: [File]
        /// Running a job again makes its files again. The newest of each name counts.
        var models: [Artifact] {
            Dictionary(grouping: artifacts, by: \.name).values.compactMap { $0.max { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) } }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map { Artifact(id: $0.id, name: $0.name, size: $0.sizeInBytes, expired: $0.expired) }
        }
    }
    struct Jobs: Decodable, Sendable { let jobs: [WorkflowJob] }
    struct WorkflowJob: Decodable, Sendable {
        struct Step: Decodable, Sendable {
            let name: String, status: String, conclusion: String?, number: Int
            let startedAt: Date?, completedAt: Date?
        }
        let id: Int, name: String, status: String, conclusion: String?
        let startedAt: Date?, completedAt: Date?, steps: [Step]?

        var model: Job {
            Job(id: id, name: name, phase: Phase(status: status, conclusion: conclusion),
                steps: (steps ?? []).map {
                    Mergrove.Step(id: $0.number, name: $0.name, phase: Phase(status: $0.status, conclusion: $0.conclusion),
                                  started: $0.startedAt, finished: $0.completedAt)
                },
                started: startedAt, finished: completedAt)
        }
    }
    struct Thread: Decodable, Sendable {
        struct Subject: Decodable, Sendable { let title: String, url: String?, type: String }
        struct Repository: Decodable, Sendable { let fullName: String }
        let id: String, reason: String, unread: Bool?, updatedAt: Date, subject: Subject, repository: Repository

        var model: InboxItem {
            InboxItem(id: id, isPullRequest: subject.type == "PullRequest", title: subject.title, repo: repository.fullName,
                      reason: Self.words[reason] ?? "You follow this", date: updatedAt,
                      target: Self.target(subject.url, type: subject.type, repo: repository.fullName),
                      isUpToYou: ["review_requested", "assign", "security_alert"].contains(reason), isRead: unread == false)
        }

        static let words = [
            "review_requested": "Review requested", "mention": "Mentioned", "assign": "Assigned to you",
            "author": "New activity on yours", "comment": "New reply", "state_change": "You closed or merged this",
            "ci_activity": "Workflow finished", "team_mention": "Team mentioned", "security_alert": "Security alert",
        ]

        /// Notifications point at API addresses that end in a number; this finds the matching place in the app.
        static func target(_ api: String?, type: String, repo: String) -> Route {
            let number = api.flatMap { $0.split(separator: "/").last }.flatMap { Int($0) }
            return switch (type, number) {
            case ("PullRequest", let number?), ("Issue", let number?): .thread(repo, number)
            case ("Release", let number?): .release(repo, number)
            case ("CheckSuite", _), ("WorkflowRun", _): .repo(repo, .runs)
            default: .repo(repo)
            }
        }
    }
    struct Node: Decodable, Sendable {
        struct Owner: Decodable, Sendable { let avatarUrl: URL?, __typename: String? }
        let owner: Owner?, viewerPermission: String?
        static func canWrite(_ permission: String?) -> Bool { ["ADMIN", "MAINTAIN", "WRITE"].contains(permission) }
        struct Count: Decodable, Sendable { let totalCount: Int }
        struct Language: Decodable, Sendable { let name: String }
        struct Branch: Decodable, Sendable {
            struct Commit: Decodable, Sendable { let messageHeadline: String? }
            let name: String?, target: Commit?
        }
        let nameWithOwner: String, description: String?, isPrivate: Bool, pushedAt: Date?, parent: Parent?
        struct Parent: Decodable, Sendable { let nameWithOwner: String }
        let primaryLanguage: Language?, pullRequests: Count?, issues: Count?, defaultBranchRef: Branch?, stargazerCount: Int?
    }
    struct Viewer: Decodable, Sendable {
        struct Pins: Decodable, Sendable {
            struct Name: Decodable, Sendable { let nameWithOwner: String? }
            let nodes: [Name]
        }
        struct PageInfo: Decodable, Sendable { let hasNextPage: Bool, endCursor: String? }
        struct Repositories: Decodable, Sendable { let nodes: [Node], pageInfo: PageInfo }
        struct Body: Decodable, Sendable { let login: String, pinnedItems: Pins, repositories: Repositories }
        let viewer: Body
    }

    /// Who you are, and what the pins show first. All that Home has to wait for.
    struct Opening: Decodable, Sendable {
        private struct Key: CodingKey {
            let stringValue: String, intValue: Int? = nil
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }
        private struct Person: Decodable { let login: String }
        let login: String, nodes: [Node]
        init(from decoder: any Decoder) throws {
            let all = try decoder.container(keyedBy: Key.self), you = Key(stringValue: "viewer")
            login = try all.decode(Person.self, forKey: you).login
            // One that is gone is left out.
            nodes = all.allKeys.filter { $0.stringValue != you.stringValue }.compactMap { try? all.decode(Node.self, forKey: $0) }
        }
    }

    static let basics = "nameWithOwner description isPrivate pushedAt parent{nameWithOwner} primaryLanguage{name} owner{avatarUrl(size:64) __typename} viewerPermission stargazerCount"
    /// Kept light on purpose: issue counts for 100 repositories make GitHub time out, and the names of their main branches take it twice as long.
    static let viewer = """
        query($a:[RepositoryAffiliation!],$c:String){viewer{login pinnedItems(first:6,types:REPOSITORY){nodes{... on Repository{nameWithOwner}}}
        repositories(first:100,after:$c,ownerAffiliations:$a,affiliations:$a,orderBy:{field:PUSHED_AT,direction:DESC})
        {nodes{\(basics)} pageInfo{hasNextPage endCursor}}}}
        """

    static func opening(_ ids: [String]) -> (String, [String: any Sendable]) {
        ids.isEmpty ? ("{viewer{login}}", [:]) : each(ids, "defaultBranchRef{name}", also: "viewer{login} ")
    }
    static func details(_ ids: [String]) -> (String, [String: any Sendable]) {
        each(ids, "pullRequests(states:OPEN){totalCount} issues(states:OPEN){totalCount} defaultBranchRef{name target{... on Commit{messageHeadline}}}")
    }
    private static func each(_ ids: [String], _ more: String, also: String = "") -> (String, [String: any Sendable]) {
        var variables: [String: any Sendable] = [:], names: [String] = [], fields: [String] = []
        for (i, id) in ids.enumerated() {
            let parts = id.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            variables["o\(i)"] = parts[0]; variables["n\(i)"] = parts[1]
            names.append("$o\(i):String!,$n\(i):String!")
            fields.append("r\(i):repository(owner:$o\(i),name:$n\(i)){...F}")
        }
        return ("""
            query(\(names.joined(separator: ","))){\(also)\(fields.joined(separator: " "))}
            fragment F on Repository{\(basics) \(more)}
            """, variables)
    }

    /// The run a pin should show: one in progress, else a workflow whose latest run on the default branch
    /// failed (a later scheduled job passing shouldn't hide that), else the newest. `runs` is newest first.
    static func pick(_ runs: [WorkflowRun], defaultBranch: String?, now: Date = .now) -> WorkflowRun? {
        if let running = runs.first(where: { $0.phase == .running }) ?? runs.first(where: { $0.phase == .waiting }) { return running }
        var seen = Set<Int>()
        for run in runs where run.headBranch == defaultBranch && seen.insert(run.workflowId).inserted {
            if run.phase == .failed, now.timeIntervalSince(run.updatedAt) < 30 * 86400 { return run }
        }
        return runs.first
    }

    static func median(_ values: [TimeInterval]) -> TimeInterval? {
        let sorted = values.filter { $0 > 0 }.sorted()
        return sorted.isEmpty ? nil : sorted[sorted.count / 2]
    }
}
