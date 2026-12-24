import SwiftUI

enum Page: String, CaseIterable { case home = "Home", inbox = "Inbox", repos = "Repositories", shared = "Shared" }

/// Who asked GitHub something. Each keeps its own failures, so an answer to one doesn't hide that another has none.
enum Asker: Hashable { case connection, runs(String), details, list, inbox, page(UUID) }

/// How much Home asks for in each of its lists. GitHub gives a hundred at most.
struct HomeSize: Equatable, Sendable {
    static let most = 100
    var mine = 12, waiting = 12
}

/// A line of news at the bottom of the window. Clicking it opens what it is about.
struct Notice: Equatable {
    let text: String, passed: Bool, route: Route?
    let at = Date.now
}

@MainActor @Observable
final class Store {
    private(set) var repos: [String: Repo] = [:]
    /// Your repositories, then other people's that you can work on, each most recently pushed first.
    private(set) var order: [String] = []
    private(set) var sharedOrder: [String] = []
    private(set) var pinned: [String] = []
    /// While pins are being edited, the ones on Home can be moved and unpinned, and a click chooses one.
    private(set) var editingPins = false
    private(set) var chosenPin: String?
    let downloads = Downloads()
    let alerts: Alerts
    private(set) var inbox: [InboxItem] = []
    private(set) var waiting = Listing<ThreadSummary>()
    private(set) var mine = Listing<ThreadSummary>()
    private(set) var homeSize = HomeSize()
    /// What the last answer was for. The rest is on its way.
    private(set) var homeLoaded = HomeSize()
    private(set) var ready = false
    private var failures: [Asker: (error: GitHubError, count: Int)] = [:]
    var page = Page.home
    /// What is open on top of the page, the last one in front.
    private(set) var path: [Route] = []
    var search = ""
    var selected: String?
    /// Read just now, with the date they had. They stay in the list, dimmed, until you leave the inbox.
    private(set) var seen: [String: Date] = [:]
    /// GitHub had more unread than fit in one answer.
    private(set) var inboxIsFull = false
    private var inboxDate = Date.now
    /// Whether the lists on Home and in the inbox have come in, so an empty one means there is nothing.
    private(set) var listsLoaded = false
    private var refreshInbox = false
    var notice: Notice?
    /// How big code is, on this Mac.
    private(set) var codeSize = CodeSize.normal
    /// Comments being written, by "owner/name#12".
    var drafts: [String: String] = [:]
    /// Goes up after every change and refresh, so what is on screen asks GitHub again.
    private(set) var edits = 0
    /// Answers already shown once, so going back to something is instant while it refreshes.
    @ObservationIgnored var kept: [String: any Sendable] = [:]
    /// Stretches the waits between questions. Tests make them short.
    @ObservationIgnored var pace = 1.0

    let demo: Bool
    /// Pins given for a test launch are not saved.
    private let testPins: [String]?
    private var client: GitHubClient?
    private let defaults: UserDefaults
    private let network: URLSessionConfiguration
    private let keychain: Keychain
    private let toolPath: String?
    private let gitHub: GitHubSignIn?
    /// Whose repositories these are.
    private(set) var account: String?
    /// Goes up when you sign in or out, which starts everything over.
    private(set) var session = 0
    private(set) var needsSignIn = false
    var asksToSignOut = false
    private(set) var signingIn: SigningIn?
    @ObservationIgnored private var signInWork: Task<Void, Never>?
    /// Just handed out by GitHub, so there is no need to ask the Keychain.
    @ObservationIgnored private var newLogin: Login?
    private var demoRuns: [String: DemoRun] = [:]
    private var nextCheck: [String: Date] = [:]
    private var typical: [Int: TimeInterval] = [:]
    /// What the last look at each pinned repository's runs found: the newest one, and those that weren't finished.
    private var looked: [String: (newest: Int, open: Set<Int>)] = [:]
    private var refreshDetails = false
    private var refreshList = false
    private var pausedUntil = Date.distantPast

    init(environment env: [String: String] = ProcessInfo.processInfo.environment, client: GitHubClient? = nil, defaults: UserDefaults = .standard,
         network: URLSessionConfiguration = .ephemeral, keychain: Keychain = Keychain()) {
        self.client = client
        self.defaults = defaults
        self.network = network
        self.keychain = keychain
        // MERGROVE_GH=/usr/bin/false acts as if the tool were signed out.
        toolPath = env["MERGROVE_GH"]
        let app = env["MERGROVE_CLIENT"] ?? Bundle.main.object(forInfoDictionaryKey: "GitHubClientID") as? String
        gitHub = app?.nonEmpty.map { GitHubSignIn(app: $0, network: network) }
        access = defaults.string(forKey: "signIn").flatMap(Access.init)
        ready = client != nil
        demo = env["MERGROVE_DEMO"] == "1"
        alerts = Alerts(defaults: defaults, demo: env["MERGROVE_DEMO"] == "1")
        editingPins = env["MERGROVE_EDIT"] == "1"
        testPins = env["MERGROVE_PINS"]?.split(separator: ",").map(String.init)
        page = env["MERGROVE_PAGE"].flatMap { name in Page.allCases.first { "\($0)" == name } } ?? .home
        if let link = env["MERGROVE_OPEN"].flatMap(URL.init), let route = Route(link: link) { path = [route] }
        if !demo, let size = CodeSize.all.first(where: { $0 == defaults.double(forKey: "codeSize") }) { codeSize = size }
        guard demo else { return }
        for repo in DemoFeed.repos(.now) {
            repos[repo.id] = repo
            if repo.owner == "sample-user" { order.append(repo.id) } else { sharedOrder.append(repo.id) }
        }
        pinned = DemoFeed.repos(.now).prefix(6).map(\.id)
        demoRuns = DemoFeed.runs(.now)
        inbox = DemoFeed.inbox(.now)
        mine.add(DemoFeed.mine(.now), total: nil)
        waiting.add(DemoFeed.waiting(.now), total: nil)
        listsLoaded = true
        stepDemo()
        ready = true
    }

    /// Why something on screen may be out of date. One lost answer isn't worth a word: the next one is seconds away.
    var problem: GitHubError? {
        // The limit says when things will work again, so it goes first. Until then nothing is asked, so it won't fail twice.
        if let limit = failures.values.first(where: { if case .limited = $0.error { true } else { false } }) { return limit.error }
        let found = failures.values.filter { !ready || $0.count > 1 || !$0.error.mayPass }.map(\.error)
        return found.first { $0 != .offline } ?? found.first
    }
    func failed(_ asker: Asker, _ error: GitHubError) { failures[asker] = (error, (failures[asker]?.count ?? 0) + 1) }
    func answered(_ asker: Asker) { if failures[asker] != nil { failures[asker] = nil } }

    var unread: [InboxItem] { inbox.filter { seen[$0.id] == nil } }
    /// The repositories with the latest pushes, without the pinned ones, which have their place already.
    var recent: [Repo] {
        let others = (order + sharedOrder).compactMap { repos[$0] }.filter { $0.pushed != nil && !isPinned($0.id) }
        return Array(others.sorted { ($0.pushed ?? .distantPast) > ($1.pushed ?? .distantPast) }.prefix(5))
    }
    var cards: [Repo] { pinned.map { repos[$0] ?? Repo(id: $0) } }
    var list: [Repo] { found(in: order) }
    /// Other people's repositories, grouped by who owns them.
    var sharedGroups: [(owner: String, repos: [Repo])] {
        let all = found(in: sharedOrder)
        var owners: [String] = []
        for repo in all where !owners.contains(repo.owner) { owners.append(repo.owner) }
        return owners.map { owner in (owner, all.filter { $0.owner == owner }) }
    }
    private func found(in ids: [String]) -> [Repo] {
        ids.compactMap { repos[$0] }.filter {
            search.isEmpty || $0.id.localizedCaseInsensitiveContains(search) || ($0.about ?? "").localizedCaseInsensitiveContains(search)
        }
    }
    /// The name alone, unless two pins share it and the owner is what tells them apart.
    func cardTitle(_ repo: Repo) -> String {
        pinned.filter { $0.repoName == repo.name }.count > 1 ? repo.id : repo.name
    }
    /// Notifications grouped by repository, the most recently active first.
    var inboxGroups: [(repo: String, items: [InboxItem])] {
        let found = inbox.filter { search.isEmpty || "\($0.title) \($0.repo)".localizedCaseInsensitiveContains(search) }
        return Dictionary(grouping: found, by: \.repo).map { ($0.key, $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.items[0].date > $1.items[0].date }
    }
    func isPinned(_ id: String) -> Bool { pinned.contains(id) }

    // MARK: Moving around

    func open(_ link: Route) {
        // A link that names the default branch leads to the same page as one that names none.
        let route = if case .repo(let id, let tab, let ref) = link, ref == repos[id]?.defaultBranch { Route.repo(id, tab) } else { link }
        if path.last != route { withAnimation(.smooth(duration: 0.28)) { path.append(route); editingPins = false } }
    }
    /// Keeps "Open on GitHub" true when you switch tabs or branches within a page.
    func moved(to route: Route) { if path.last?.repo == route.repo { path[path.count - 1] = route } }
    func back() { if !path.isEmpty { withAnimation(.smooth(duration: 0.24)) { _ = path.removeLast() } } }
    func show(_ page: Page) {
        withAnimation(.smooth(duration: 0.24)) {
            if self.page == .inbox, page != .inbox { inbox.removeAll { seen[$0.id] != nil } }
            path = []
            self.page = page
            editingPins = false
        }
        search = ""
    }
    /// Shows an item in the inbox's reader.
    func read(_ item: InboxItem) {
        withAnimation(.snappy(duration: 0.24)) { selected = item.id }
        // Passing over something with the arrow keys isn't reading it.
        Task {
            try? await Task.sleep(for: .seconds(1))
            if selected == item.id, page == .inbox { markRead([item]) }
        }
    }
    func markRead(_ items: [InboxItem]) {
        let fresh = items.filter { seen[$0.id] == nil }
        for item in fresh { seen[item.id] = item.date }
        guard !demo, let client else { return }
        Task {
            for item in fresh {
                do { try await client.apply(.markRead(item.id)) }
                catch { seen[item.id] = nil; say((error as? GitHubError)?.message ?? "That couldn't be marked as read", passed: false) }
            }
        }
    }
    func markAllRead() async {
        if let problem = await apply(.markAllRead(inboxDate)) { say(problem, passed: false); return }
        for item in inbox { seen[item.id] = item.date }
        inboxIsFull = false
    }
    func readNext(_ step: Int) {
        let items = inboxGroups.flatMap(\.items)
        guard !items.isEmpty else { return }
        let now = items.firstIndex { $0.id == selected }
        read(items[min(max((now ?? (step > 0 ? -1 : items.count)) + step, 0), items.count - 1)])
    }

    /// One size up (1) or down (-1), or back to normal (0).
    func zoom(_ step: Int) {
        codeSize = step == 0 ? CodeSize.normal : CodeSize.next(codeSize, step)
        if !demo { defaults.set(codeSize, forKey: "codeSize") }
    }

    /// Turns the alerts about finished runs on or off.
    func tellMe(_ wanted: Bool) async {
        if let problem = await alerts.turn(wanted) { say(problem, passed: false) }
        else if wanted { say("Mergrove tells you when runs finish, as long as it's open") }
    }
    /// Opens what an alert was about.
    func openRun(_ run: Int, of repo: String) {
        let route = Route.run(repo, run)
        if notice?.route == route { notice = nil }
        open(route)
    }

    // MARK: Changes

    func say(_ text: String, passed: Bool = true, route: Route? = nil) { notice = Notice(text: text, passed: passed, route: route) }

    /// Sends one change and refreshes what it touched. Returns what went wrong, if anything did.
    func apply(_ change: Change) async -> String? {
        do { try await github().apply(change) }
        catch { return (error as? GitHubError)?.message ?? "That didn't work" }
        // The lists on Home come from GitHub's search, which takes a while to notice.
        switch change {
        case .merge(let repo, let number, _, _), .setOpen(let repo, let number, _, false):
            mine.remove("\(repo)#\(number)")
            waiting.remove("\(repo)#\(number)")
        default: break
        }
        edits += 1
        refreshDetails = true
        refreshInbox = true
        return nil
    }
    func rerun(_ repo: String, _ run: Int) async -> String? {
        if let problem = await apply(.rerunFailed(repo, run)) { return problem }
        say("Running the failed jobs again", route: .run(repo, run))
        // It takes GitHub a moment to show the run as started.
        Task {
            for _ in 0..<3 {
                try? await Task.sleep(for: .seconds(2.5))
                nextCheck[repo] = nil
                edits += 1
            }
        }
        return nil
    }

    // MARK: Signing in

    /// How Mergrove gets its login. As long as you haven't chosen, it tries GitHub's command line tool.
    enum Access: String { case tool, own, none }
    enum SigningIn: Equatable { case asking, waiting(GitHubSignIn.Code), failed(String) }
    private(set) var access: Access? { didSet { defaults.set(access?.rawValue, forKey: "signIn") } }
    var canSignIn: Bool { gitHub != nil }

    func signIn() {
        guard let gitHub else { return }
        signInWork?.cancel()
        signingIn = .asking
        signInWork = Task {
            do {
                let code = try await gitHub.code()
                try Task.checkCancellation()
                signingIn = .waiting(code)
                let login = try await gitHub.approval(of: code)
                try Task.checkCancellation()
                let saved = await Task.detached { [keychain] in keychain.save(login) }.value
                newLogin = login
                start(over: .own)
                if !saved { say("Your login couldn't be saved, so you'll be asked again next time", passed: false) }
                NSApplication.shared.activate()
            } catch {
                guard !Task.isCancelled else { return }
                signingIn = .failed((error as? GitHubError ?? .unreadable).message)
            }
        }
    }
    func cancelSignIn() { signInWork?.cancel(); signingIn = nil }
    func useTool() { cancelSignIn(); start(over: .tool) }

    func signOut() {
        Task.detached { [keychain] in keychain.delete() }
        forget()
        start(over: Access.none)
    }
    private func start(over choice: Access) {
        access = choice
        client = nil
        ready = false
        failures = [:]
        signingIn = nil
        pausedUntil = .distantPast
        needsSignIn = choice == .none
        session += 1
    }

    private func connect() async {
        var made: GitHubClient?
        while !Task.isCancelled, !ready, access != Access.none {
            await attempt(.connection) {
                let client: GitHubClient
                if let made { client = made } else { client = GitHubClient(try await self.logins(), config: self.network) }
                made = client
                try await self.loadList(client)
                self.client = client
                self.needsSignIn = false
                // Not animated: together with the toolbar changing, the window sometimes kept showing the spinner.
                self.ready = true
            }
            guard !Task.isCancelled, !ready else { return }
            let problem = failures[.connection]?.error
            needsSignIn = problem == .noCLI || problem == .signedOut || problem == .loginEnded
            // Asking the Keychain again and again could mean a password window every few seconds.
            if problem == .loginEnded { return }
            if problem == .signedOut { made = nil }
            try? await Task.sleep(for: .seconds(5))
        }
        if !Task.isCancelled, access == Access.none { needsSignIn = true }
    }
    private func logins() async throws -> Logins {
        guard access == .own else { return Logins(Login(token: try await GitHubCLI.token(toolPath)), source: .tool(path: toolPath)) }
        guard let gitHub else { throw GitHubError.loginEnded }
        var login = newLogin
        newLogin = nil
        if login == nil { login = await Task.detached { [keychain] in keychain.load() }.value }
        guard let login else { throw GitHubError.loginEnded }
        return Logins(login, source: .own(gitHub) { [keychain] in keychain.save($0) })
    }

    /// Pins and unsent comments belong to one person. Someone else starts with their own.
    private func know(_ login: String) {
        account = login
        guard !demo, testPins == nil else { return }
        if let last = defaults.string(forKey: "account"), last != login {
            forget()
            account = login
            // Put aside, not thrown away: they are back when the first person signs in again.
            defaults.set(defaults.object(forKey: "pins"), forKey: "pins of \(last)")
            defaults.set(defaults.object(forKey: "pins of \(login)"), forKey: "pins")
        }
        defaults.set(login, forKey: "account")
    }
    private func forget() {
        repos = [:]; order = []; sharedOrder = []; pinned = []; inbox = []; waiting = Listing(); mine = Listing(); homeSize = HomeSize(); homeLoaded = HomeSize(); seen = [:]; kept = [:]; drafts = [:]
        path = []; page = .home; search = ""; selected = nil; notice = nil; editingPins = false; chosenPin = nil; downloads.stopAll()
        listsLoaded = false; account = nil; nextCheck = [:]; typical = [:]; looked = [:]; alerts.clear()
    }

    // MARK: Pins

    /// The place of the pin the arrow keys move from, while pins are being edited.
    var chosenPlace: Int? { editingPins ? pinned.firstIndex { $0 == chosenPin } ?? pinned.indices.first : nil }
    func editPins(_ id: String? = nil) {
        if page != .home || !path.isEmpty { show(.home) }
        withAnimation(.smooth(duration: 0.28)) {
            chosenPin = id ?? pinned.first { $0 == chosenPin } ?? pinned.first
            editingPins = !pinned.isEmpty
        }
    }
    func stopEditingPins() { withAnimation(.smooth(duration: 0.28)) { editingPins = false } }
    func choosePin(_ id: String) { withAnimation(.smooth(duration: 0.28)) { chosenPin = id } }

    func togglePin(_ id: String) {
        if let i = pinned.firstIndex(of: id) { pinned.remove(at: i) } else { pinned.append(id) }
        if pinned.isEmpty { editingPins = false }
        pinsChanged()
    }
    func movePin(_ id: String, to place: Int) {
        guard let from = pinned.firstIndex(of: id), pinned.indices.contains(place), from != place else { return }
        pinned.insert(pinned.remove(at: from), at: place)
        pinsChanged()
    }
    /// Your repository that someone else forked. GitHub lets you into forks of private ones, so they are among the shared.
    func original(of repo: Repo) -> String? { repo.parent.flatMap { order.contains($0) && !order.contains(repo.id) ? $0 : nil } }
    func kind(_ id: String) -> Bullet.Kind {
        order.contains(id) ? .yours : repos[id].flatMap(original) != nil ? .copy : .theirs
    }
    private func pinsChanged() {
        // Nobody asks about an unpinned one any more, so nothing would clear its failure.
        failures = failures.filter { if case .runs(let id) = $0.key { pinned.contains(id) } else { true } }
        // Pinned again later, what finished in between isn't news.
        looked = looked.filter { pinned.contains($0.key) }
        refreshDetails = true
        if !demo, testPins == nil { defaults.set(pinned, forKey: "pins") }
    }

    // MARK: One-off questions, asked by the page that shows the answer

    private func github() throws -> GitHubClient {
        guard let client else { throw demo ? GitHubError.sample : GitHubError.offline }
        return client
    }
    private func parts(_ repo: String) -> [String: any Sendable] {
        let parts = repo.split(separator: "/", maxSplits: 1).map(String.init)
        return ["o": parts.first ?? "", "n": parts.last ?? ""]
    }
    /// An issue or pull request with at least so many of its newest comments, and all of its checks.
    func thread(_ repo: String, _ number: Int, comments: Int = 0) async throws -> ThreadDetail {
        let client = try github()
        let answer: API.ThreadAnswer = try await client.query(API.thread, parts(repo).merging(["k": number]) { $1 })
        guard let found = answer.repository?.issueOrPullRequest else { throw GitHubError.server(404) }
        var earlier: [API.FullThread.Comment] = [], before = found.comments.previous
        while let cursor = before, found.comments.nodes.count + earlier.count < comments {
            let answer: API.EarlierAnswer = try await client.query(API.earlier, parts(repo).merging(["k": number, "c": cursor]) { $1 })
            guard let page = answer.repository?.issueOrPullRequest?.comments else { break }
            earlier = page.nodes + earlier; before = page.previous
        }
        // Every one of them counts: a merge asks first when a check has failed.
        var checks: [API.FullThread.Context] = [], after = found.contexts?.next
        while let cursor = after, let head = found.headRefOid {
            let answer: API.ChecksAnswer = try await client.query(API.moreChecks, parts(repo).merging(["h": head, "c": cursor]) { $1 })
            guard let page = answer.repository?.object?.statusCheckRollup?.contexts else { break }
            checks += page.nodes; after = page.next
        }
        guard var thread = answer.repository?.model(repo: repo, earlier: earlier, checks: checks) else { throw GitHubError.server(404) }
        thread.hasEarlierComments = before != nil
        return thread
    }
    func files(_ repo: String, _ number: Int) async throws -> [FileChange] {
        let files: [API.File] = try await github().get("repos/\(repo)/pulls/\(number)/files?per_page=100")
        return files.map(\.model)
    }
    func commit(_ repo: String, _ sha: String) async throws -> API.FullCommit { try await github().get("repos/\(repo)/commits/\(Self.escape(sha))") }
    func pulls(_ repo: String, open: Bool, count: Int = 0) async throws -> Listing<ThreadSummary> {
        try await threads(count, parts(repo).merging(["s": open ? ["OPEN"] : ["MERGED", "CLOSED"]]) { $1 }) { client, variables in
            let answer: API.Pulls = try await client.query(API.pulls, variables)
            return answer.repository?.pullRequests
        }
    }
    func issues(_ repo: String, open: Bool, count: Int = 0) async throws -> Listing<ThreadSummary> {
        try await threads(count, parts(repo).merging(["s": [open ? "OPEN" : "CLOSED"]]) { $1 }) { client, variables in
            let answer: API.Issues = try await client.query(API.issues, variables)
            return answer.repository?.issues
        }
    }
    /// Asks for one page after another until there are enough.
    private func threads(_ count: Int, _ variables: [String: any Sendable],
                         _ ask: (GitHubClient, [String: any Sendable]) async throws -> API.Nodes<API.Item>?) async throws -> Listing<ThreadSummary> {
        let client = try github()
        var list = Listing<ThreadSummary>(), variables = variables, next: String?
        repeat {
            guard let page = try await ask(client, variables) else { throw GitHubError.server(404) }
            list.add(page.nodes.map(\.model), total: page.totalCount)
            next = page.next
            variables["c"] = next
        } while next != nil && list.count < count
        list.hasMore = next != nil
        return list
    }
    func runs(_ repo: String, count: Int = 0) async throws -> Listing<Run> {
        let client = try github()
        var list = Listing<Run>(), page = 1
        repeat {
            let answer: API.Runs = try await client.get("repos/\(repo)/actions/runs?per_page=40" + (page == 1 ? "" : "&page=\(page)"))
            list.add(answer.workflowRuns.map { $0.model() }, total: answer.totalCount)
            list.hasMore = answer.workflowRuns.count == 40 && list.count < answer.totalCount ?? .max
            page += 1
        } while list.hasMore && list.count < count
        return list
    }
    /// All jobs of a run. A big matrix has hundreds, and the one that failed may well be the last.
    private func jobs(_ repo: String, _ run: Int, _ client: GitHubClient) async throws -> [Job] {
        var list = Listing<Job>()
        for page in 1...10 {
            let answer: API.Jobs = try await client.get("repos/\(repo)/actions/runs/\(run)/jobs?per_page=100" + (page == 1 ? "" : "&page=\(page)"))
            list.add(answer.jobs.map(\.model), total: nil)
            if answer.jobs.count < 100 { break }
        }
        return list.items
    }
    /// How many rows a list had when it was last on screen.
    func known(_ key: String) -> Int { (kept[key] as? any Counted)?.count ?? 0 }
    func run(_ repo: String, _ id: Int) async throws -> Run {
        let client = try github()
        async let run: API.WorkflowRun = client.get("repos/\(repo)/actions/runs/\(id)")
        async let jobs = jobs(repo, id, client)
        async let files: API.Artifacts = client.get("repos/\(repo)/actions/runs/\(id)/artifacts?per_page=100")
        let found = try await run
        // A run is worth showing without its files.
        return found.model(jobs: try await jobs, artifacts: (try? await files.models) ?? [], typical: found.phase.isActive ? await usualLength(repo, found.workflowId, client) : nil)
    }
    func download(_ file: Artifact, from repo: String) {
        do { downloads.start(file, from: repo, try github()) }
        catch { say((error as? GitHubError)?.message ?? "That didn't work", passed: false) }
    }
    func log(_ repo: String, job: Int) async throws -> [LogText.Line] {
        let raw = try await github().log(repo, job: job)
        return await Task.detached { LogText.parse(raw) }.value
    }
    func readme(_ repo: String, ref: String = "HEAD") async throws -> String {
        do { return String(decoding: try await github().raw("repos/\(repo)/readme" + (ref == "HEAD" ? "" : "?ref=\(Self.escape(ref))")), as: UTF8.self) }
        catch GitHubError.server(404) { throw GitHubError.refused("There is no readme here. The files are under Code.") }
    }
    func branches(_ repo: String, search: String? = nil) async throws -> Branches {
        let answer: API.BranchAnswer = try await github().query(API.branches, search.map { parts(repo).merging(["q": $0]) { $1 } } ?? parts(repo))
        guard let found = answer.model(searched: search != nil) else { throw GitHubError.server(404) }
        if search == nil { kept["branches/\(repo)"] = found }
        return found
    }
    /// Where a link's branch ends and its path begins. An empty path means the link names only a branch.
    func place(_ repo: String, _ path: String, ref: String) async throws -> (ref: String, path: String) {
        guard ref != "HEAD", ref != repos[repo]?.defaultBranch, !(ref.count == 40 && ref.allSatisfy(\.isHexDigit)), let next = path.split(separator: "/").first else { return (ref, path) }
        let refs: [API.GitRef] = (try? await github().get("repos/\(repo)/git/matching-refs/heads/\(Self.escape("\(ref)/\(next)"))?per_page=100")) ?? []
        return API.split("\(ref)/\(path)", branches: refs.map { String($0.ref.dropFirst("refs/heads/".count)) }) ?? (ref, path)
    }
    func folder(_ repo: String, _ path: String, ref: String = "HEAD") async throws -> [API.Entry] {
        let entries: [API.Entry] = try await github().get(Self.contents(repo, path, ref))
        return entries.sorted { ($0.isFolder ? 0 : 1, $0.name.lowercased()) < ($1.isFolder ? 0 : 1, $1.name.lowercased()) }
    }
    func file(_ repo: String, _ path: String, ref: String = "HEAD") async throws -> Data { try await github().raw(Self.contents(repo, path, ref)) }
    func code(_ repo: String, _ path: String, ref: String) async throws -> CodeFile {
        let data = try await file(repo, path, ref: ref)
        return await Task.detached { CodeFile(data, path: path) }.value
    }
    private static func contents(_ repo: String, _ path: String, _ ref: String) -> String {
        "repos/\(repo)/contents/\(escape(path))" + (ref == "HEAD" ? "" : "?ref=\(escape(ref))")
    }
    func repoFile(_ repo: String, _ path: String, ref: String) async -> Data? {
        try? await file(repo, path.split(separator: "/").filter { $0 != "." }.joined(separator: "/"), ref: ref)
    }
    func release(_ repo: String, _ id: Int) async throws -> API.Release { try await github().get("repos/\(repo)/releases/\(id)") }
    nonisolated static func escape(_ path: String) -> String {
        path.split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) ?? "" }.joined(separator: "/")
    }

    // MARK: Keeping up to date

    /// Asks GitHub again for everything on screen: the open page as well as the cards and lists.
    func refresh() {
        nextCheck = [:]
        refreshDetails = true
        refreshList = true
        refreshInbox = true
        edits += 1
        pausedUntil = .distantPast
    }

    func start() async {
        if demo {
            while !Task.isCancelled { stepDemo(); clearNotice(); try? await Task.sleep(for: .seconds(1)) }
            return
        }
        if !ready { await connect() }
        guard ready, !Task.isCancelled else { return }
        async let runs: Void = watchRuns()
        async let details: Void = watchDetails()
        async let inbox: Void = watchInbox()
        _ = await (runs, details, inbox)
    }

    /// Runs one piece of work, keeping what is already on screen if GitHub can't answer.
    @discardableResult
    private func attempt(_ asker: Asker, _ work: () async throws -> Void) async -> Bool {
        guard Date.now >= pausedUntil else { return false }
        do { try await work(); answered(asker); return true }
        catch _ where Task.isCancelled {}
        catch let error as GitHubError {
            failed(asker, error)
            if error == .loginEnded, ready { failures = failures.filter { $0.key == asker }; client = nil; ready = false; needsSignIn = true; session += 1 }
            if case .limited(let until) = error { pausedUntil = until }
        }
        catch is CancellationError {}
        catch { failed(asker, .unreadable) }
        return false
    }
    /// How old a list may get before it is asked for again. Sooner when the last try failed.
    private func patience(_ seconds: Double, failed: Bool) -> Double { failed ? 15 * pace : seconds }

    private var visible: Bool { NSApplication.shared.occlusionState.contains(.visible) }

    private func watchRuns() async {
        while !Task.isCancelled {
            let due = pinned.filter { (nextCheck[$0] ?? .distantPast) <= .now }
            await withTaskGroup(of: Void.self) { group in
                for id in due { group.addTask { await self.attempt(.runs(id)) { try await self.checkRuns(id) } } }
            }
            // A failed check waits as long as a quiet one instead of retrying every second.
            for id in due where (nextCheck[id] ?? .distantPast) <= .now { nextCheck[id] = .now + 20 * pace }
            clearNotice()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func watchDetails() async {
        var lastDetails = Date.distantPast, lastList = Date.now, detailsFailed = false, listFailed = false
        while !Task.isCancelled {
            if refreshDetails || Date.now.timeIntervalSince(lastDetails) > patience(visible ? 60 : 300, failed: detailsFailed) {
                refreshDetails = false
                lastDetails = .now
                detailsFailed = await !attempt(.details) { try await self.loadDetails() }
            }
            if refreshList || Date.now.timeIntervalSince(lastList) > patience(600, failed: listFailed), let client {
                refreshList = false
                lastList = .now
                listFailed = await !attempt(.list) { try await self.loadList(client) }
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func watchInbox() async {
        var last = Date.distantPast, failed = false
        while !Task.isCancelled {
            guard refreshInbox || Date.now.timeIntervalSince(last) > patience(visible ? 60 : 300, failed: failed) else { try? await Task.sleep(for: .seconds(1)); continue }
            refreshInbox = false
            last = .now
            failed = await !attempt(.inbox) {
                guard let client = self.client else { return }
                let asked = Date.now, size = self.homeSize
                async let threads: [API.Thread] = client.get("notifications?per_page=50")
                async let home: API.Home = client.query(API.home, ["mine": size.mine, "waiting": size.waiting])
                let (items, lists) = try await (threads.map(\.model), home)
                guard self.client === client else { return }
                withAnimation(.smooth) {
                    self.inboxDate = asked
                    self.listsLoaded = true
                    self.inboxIsFull = items.count == 50
                    self.take(items)
                    self.homeLoaded = size
                    self.mine = API.Home.list(lists.mine)
                    self.waiting = API.Home.list(lists.review, lists.assigned)
                }
            }
        }
    }
    func showMore(_ list: WritableKeyPath<HomeSize, Int>) {
        homeSize[keyPath: list] = homeSize[keyPath: list] < 50 ? 50 : HomeSize.most
        refreshInbox = true
    }
    /// Takes a fresh list of unread items, keeping the ones you just read in place while you're in the inbox.
    func take(_ items: [InboxItem]) {
        // Something you read that has a newer date has news.
        for item in items { if let read = seen[item.id], item.date > read { seen[item.id] = nil } }
        let ids = Set(items.map(\.id))
        let reading = page == .inbox ? inbox.filter { seen[$0.id] != nil && !ids.contains($0.id) } : []
        inbox = items.filter { page == .inbox || seen[$0.id] == nil } + reading
    }

    private func loadList(_ client: GitHubClient) async throws {
        async let own = everything(["OWNER"], client)
        async let others = everything(["COLLABORATOR", "ORGANIZATION_MEMBER"], client)
        let began = session
        let (mine, shared) = try await (own, others)
        guard session == began else { throw CancellationError() }
        know(mine.login)
        for node in mine.nodes + shared.nodes { merge(node) }
        order = mine.nodes.map(\.nameWithOwner)
        sharedOrder = shared.nodes.map(\.nameWithOwner)
        guard !ready else { return }
        let profile = mine.pins
        pinned = testPins ?? defaults.stringArray(forKey: "pins") ?? (profile.isEmpty ? Array(order.prefix(6)) : profile)
    }

    /// All pages of a repository list, up to a thousand.
    private func everything(_ kinds: [String], _ client: GitHubClient) async throws -> (nodes: [API.Node], pins: [String], login: String) {
        var nodes: [API.Node] = [], pins: [String] = [], login = "", cursor: String?
        for _ in 0..<10 {
            var variables: [String: any Sendable] = ["a": kinds]
            if let cursor { variables["c"] = cursor }
            let answer: API.Viewer = try await client.query(API.viewer, variables)
            nodes += answer.viewer.repositories.nodes
            login = answer.viewer.login
            pins = answer.viewer.pinnedItems.nodes.compactMap(\.nameWithOwner)
            let page = answer.viewer.repositories.pageInfo
            guard page.hasNextPage, let next = page.endCursor else { break }
            cursor = next
        }
        return (nodes, pins, login)
    }

    private func loadDetails() async throws {
        // Open pages show counts and need to know what you may do there, pinned or not.
        let open = path.map(\.repo)
        let ids = Array(Set(pinned + open)).sorted()
        guard let client, !ids.isEmpty else { return }
        let (text, variables) = API.details(ids)
        let answer: [String: API.Node?] = try await client.query(text, variables)
        guard self.client === client else { return }
        for case let node? in answer.values { merge(node) }
    }
    func loadCounts() { refreshDetails = true }

    private func merge(_ node: API.Node) {
        var repo = repos[node.nameWithOwner] ?? Repo(id: node.nameWithOwner)
        repo.about = node.description
        repo.language = node.primaryLanguage?.name
        repo.isPrivate = node.isPrivate
        repo.canWrite = API.Node.canWrite(node.viewerPermission)
        if let picture = node.owner?.avatarUrl { repo.ownerPicture = picture }
        repo.pushed = node.pushedAt
        repo.parent = node.parent?.nameWithOwner
        if let branch = node.defaultBranchRef {
            repo.defaultBranch = branch.name
            if let commit = branch.target?.messageHeadline, !commit.isEmpty { repo.commit = commit }
        }
        if let count = node.pullRequests { repo.pullRequests = count.totalCount }
        if let count = node.issues { repo.issues = count.totalCount }
        repos[repo.id] = repo
    }

    func checkRuns(_ id: String) async throws {
        guard let client else { return }
        let answer: API.Runs
        do { answer = try await client.get("repos/\(id)/actions/runs?per_page=20") }
        catch GitHubError.server(403), GitHubError.server(404) {
            // One repository that is gone or off limits shouldn't look like GitHub being down.
            repos[id, default: Repo(id: id)].checked = true
            return
        }
        let before = repos[id]?.run
        let chosen = API.pick(answer.workflowRuns, defaultBranch: repos[id]?.defaultBranch)

        var run: Run?
        if let chosen {
            let unchanged = before?.id == chosen.id && before?.phase == chosen.phase && !chosen.phase.isActive
            if unchanged { run = before } else {
                run = chosen.model(jobs: try await jobs(id, chosen.id, client), typical: await usualLength(id, chosen.workflowId, client))
            }
        }
        var repo = repos[id] ?? Repo(id: id)
        repo.run = run
        repo.checked = true
        withAnimation(.smooth) { repos[id] = repo }

        announce(id, ended(in: answer.workflowRuns, of: id))
        let active = run?.phase.isActive == true
        nextCheck[id] = .now + (active ? (visible ? 5 : 15) : (visible ? 20 : 60)) * pace
    }

    private func usualLength(_ id: String, _ workflow: Int, _ client: GitHubClient) async -> TimeInterval? {
        if let known = typical[workflow] { return known }
        let answer: API.Runs? = try? await client.get("repos/\(id)/actions/workflows/\(workflow)/runs?status=success&per_page=10")
        let length = answer.flatMap { API.median($0.workflowRuns.map(\.length)) }
        typical[workflow] = length
        return length
    }

    /// The runs that finished since the last look, also short ones that were never seen running. The first look only takes note.
    private func ended(in runs: [API.WorkflowRun], of id: String) -> [Run] {
        let last = looked[id]
        looked[id] = (max(last?.newest ?? 0, runs.map(\.id).max() ?? 0), Set(runs.filter { $0.phase.isActive || $0.phase == .blocked }.map(\.id)))
        guard let last else { return [] }
        return runs.filter { [.passed, .failed, .cancelled].contains($0.phase) && ($0.id > last.newest || last.open.contains($0.id)) }.map { $0.model() }
    }

    private func announce(_ id: String, _ runs: [Run]) {
        // The one that needs you most is what a click opens.
        guard let run = runs.first(where: { $0.phase == .failed }) ?? runs.first(where: { $0.phase != .passed }) ?? runs.first else { return }
        let length = Format.duration(run.elapsed(at: .now)), failed = runs.count { $0.phase == .failed }, cancelled = runs.count { $0.phase == .cancelled }
        let text = if runs.count > 1 { "\(runs.count) runs finished\(failed > 0 ? ", \(failed) failed" : "")\(cancelled > 0 ? ", \(cancelled) cancelled" : "")" }
        else {
            switch run.phase {
            case .passed: "\(run.workflow) passed in \(length)"
            case .failed: "\(run.workflow) failed after \(length)"
            default: "\(run.workflow) was cancelled"
            }
        }
        let name = cardTitle(repos[id] ?? Repo(id: id))
        say("\(name): \(text)", passed: run.phase == .passed, route: .run(id, run.id))
        Task { if let problem = await alerts.tell(Alert(title: name, text: text, repo: id, run: run.id)) { say(problem, passed: false) } }
    }
    private func clearNotice() {
        if let notice, Date.now.timeIntervalSince(notice.at) > 7 { self.notice = nil }
    }

    private func stepDemo() {
        for (id, script) in demoRuns {
            let before = repos[id]?.run, run = script.run(at: .now)
            if before != run { withAnimation(.smooth) { repos[id]?.run = run } }
            if let before, before.phase.isActive, !run.phase.isActive { announce(id, [run]) }
        }
    }
}
