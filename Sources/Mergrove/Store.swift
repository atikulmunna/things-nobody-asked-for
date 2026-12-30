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
    /// For news about alerts: a click opens macOS's settings for them.
    var opensSettings = false
    /// A click asks whether to install the new version.
    var offersUpdate = false
    /// Stays until there is an answer, instead of a few seconds.
    var waits = false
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
    let account: Account
    let downloads = Downloads()
    /// Where copied text goes. Tests have their own, so they leave yours alone.
    @ObservationIgnored var clipboard = NSPasteboard.general
    let alerts: Alerts
    let updater: Updater
    @ObservationIgnored private(set) lazy var watcher = Watcher(self)
    private(set) var inbox: [InboxItem] = []
    private(set) var waiting = Listing<ThreadSummary>()
    private(set) var mine = Listing<ThreadSummary>()
    private(set) var homeSize = HomeSize()
    /// What the last answer was for. The rest is on its way.
    private(set) var homeLoaded = HomeSize()
    private(set) var ready = false
    private(set) var failures: [Asker: (error: GitHubError, count: Int)] = [:]
    var page = Page.home
    /// What is open on top of the page, the last one in front.
    private(set) var path: [Route] = []
    var search = ""
    var selected: String?
    /// Read here, with the date they had, because GitHub takes a moment to notice.
    private(set) var seen: [String: Date] = [:]
    /// What you opened while it was unread. It keeps its place in the list until you open something else.
    private(set) var opened: String?
    /// How many pages of all notifications came in, and whether there are older ones.
    private(set) var inboxPages = 1
    private(set) var inboxHasMore = false
    /// GitHub had more unread than fit in one answer.
    private(set) var inboxIsFull = false
    private var inboxDate = Date.now
    /// Whether the lists on Home and in the inbox have come in, so an empty one means there is nothing.
    private(set) var listsLoaded = false
    /// Whether your repositories and the shared ones are here. Home doesn't wait for them.
    private(set) var reposLoaded = false
    var notice: Notice?
    /// How big code is, on this Mac.
    private(set) var codeSize = CodeSize.normal
    /// Accounts you marked as an organization, because GitHub takes them for a person.
    private(set) var organizations: Set<String> = []
    /// Comments being written, by "owner/name#12".
    var drafts: [String: String] = [:]
    /// What the graphs of repositories count and how far back they go, the same on every page.
    var measure = Measure.commits
    var span = Span.all
    /// Goes up after every change and refresh, so what is on screen asks GitHub again.
    private(set) var edits = 0
    /// Answers already shown once, so going back to something is instant while it refreshes.
    @ObservationIgnored var kept: [String: any Sendable] = [:]
    @ObservationIgnored private var partsAsked: [String: (date: Date, edits: Int)] = [:]
    /// Stretches the waits between questions. Tests make them short.
    @ObservationIgnored var pace = 1.0

    let demo: Bool
    /// Pins given for a test launch are not saved.
    private let testPins: [String]?
    private(set) var client: GitHubClient?
    private let defaults: UserDefaults
    var asksToSignOut = false
    /// For testing updates: installs a new version without asking.
    private let installsUpdates: Bool

    init(environment env: [String: String] = ProcessInfo.processInfo.environment, client: GitHubClient? = nil, defaults: UserDefaults = .standard,
         network: URLSessionConfiguration = .ephemeral, keychain: Keychain = Keychain()) {
        self.client = client
        self.defaults = defaults
        account = Account(environment: env, defaults: defaults, network: network, keychain: keychain)
        ready = client != nil
        demo = env["MERGROVE_DEMO"] == "1"
        alerts = Alerts(defaults: defaults, demo: env["MERGROVE_DEMO"] == "1")
        updater = Updater(defaults: defaults, network: network)
        editingPins = env["MERGROVE_EDIT"] == "1"
        installsUpdates = env["MERGROVE_UPDATE"] == "1"
        testPins = env["MERGROVE_PINS"]?.split(separator: ",").map(String.init)
        page = env["MERGROVE_PAGE"].flatMap { name in Page.allCases.first { "\($0)" == name } } ?? .home
        if let link = env["MERGROVE_OPEN"].flatMap(URL.init), let route = Route(link: link) { path = [route] }
        if !demo { organizations = Set(defaults.stringArray(forKey: "organizations") ?? []) }
        if !demo, let size = CodeSize.all.first(where: { $0 == defaults.double(forKey: "codeSize") }) { codeSize = size }
        account.changed = { [weak self] in self?.startOver($0) }
        updater.tell = { [weak self] in self?.notice = $0 }
        guard demo else { return }
        for repo in DemoFeed.repos(.now) {
            repos[repo.id] = repo
            if repo.owner == DemoFeed.you { order.append(repo.id) } else { sharedOrder.append(repo.id) }
        }
        pinned = DemoFeed.pins
        inbox = DemoFeed.inbox(.now)
        mine.add(DemoFeed.mine(.now), total: nil)
        waiting.add(DemoFeed.waiting(.now), total: nil)
        listsLoaded = true; reposLoaded = true
        watcher.stepDemo()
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

    func isRead(_ item: InboxItem) -> Bool { item.isRead || seen[item.id] != nil }
    var unread: [InboxItem] { inbox.filter { !isRead($0) } }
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
    /// Somebody else's repository with the same name as another one of yours or theirs, so the name alone doesn't say which it is.
    func needsOwner(_ id: String) -> Bool {
        kind(id) != .yours && (order + sharedOrder).contains { $0 != id && $0.repoName == id.repoName }
    }
    func isOrganization(_ owner: String) -> Bool {
        organizations.contains(owner) || repos.values.contains { $0.ownerIsOrganization && $0.owner == owner }
    }
    func markOrganization(_ owner: String) {
        organizations.formSymmetricDifference([owner])
        if !demo { defaults.set(organizations.sorted(), forKey: "organizations") }
    }
    private var foundInInbox: [InboxItem] { inbox.filter { search.isEmpty || "\($0.title) \($0.repo)".localizedCaseInsensitiveContains(search) } }
    /// Below the unread ones, the latest first.
    var readItems: [InboxItem] { foundInInbox.filter { isRead($0) && $0.id != opened }.sorted { $0.date > $1.date } }
    /// Unread notifications grouped by repository, the most recently active first.
    var inboxGroups: [(repo: String, items: [InboxItem])] {
        Dictionary(grouping: foundInInbox.filter { !isRead($0) || $0.id == opened }, by: \.repo).map { ($0.key, $0.value.sorted { $0.date > $1.date }) }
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
            opened = nil
            path = []
            self.page = page
            editingPins = false
        }
        search = ""
    }
    /// Shows an item in the inbox's reader.
    func read(_ item: InboxItem, passing: Bool = false) {
        withAnimation(.snappy(duration: 0.24)) {
            if opened != item.id { opened = isRead(item) ? nil : item.id }
            selected = item.id
        }
        guard passing else { markRead([item]); return }
        // Passing over something with the arrow keys isn't reading it.
        Task {
            try? await Task.sleep(for: .seconds(1))
            if selected == item.id, page == .inbox { markRead([item]) }
        }
    }
    func markRead(_ items: [InboxItem]) {
        let fresh = items.filter { !isRead($0) }
        withAnimation(.snappy(duration: 0.24)) { for item in fresh { seen[item.id] = item.date } }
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
        withAnimation(.snappy(duration: 0.24)) {
            opened = nil
            for item in unread { seen[item.id] = item.date }
        }
        inboxIsFull = false
    }
    /// The next fifty notifications further back.
    func showOlder() async {
        do {
            let client = try github(), page = try await client.notifications(all: inboxPages + 1)
            guard self.client === client else { return }
            let known = Set(inbox.map(\.id))
            withAnimation(.smooth) { inbox += page.filter { !known.contains($0.id) } }
            inboxPages += 1
            inboxHasMore = page.count == 50
        } catch { say((error as? GitHubError)?.message ?? "Older notifications couldn't be loaded", passed: false) }
    }
    func readNext(_ step: Int) {
        let items = inboxGroups.flatMap(\.items) + readItems
        guard !items.isEmpty else { return }
        let now = items.firstIndex { $0.id == selected }
        read(items[min(max((now ?? (step > 0 ? -1 : items.count)) + step, 0), items.count - 1)], passing: true)
    }

    /// One size up (1) or down (-1), or back to normal (0).
    func zoom(_ step: Int) {
        codeSize = step == 0 ? CodeSize.normal : CodeSize.next(codeSize, step)
        if !demo { defaults.set(codeSize, forKey: "codeSize") }
    }

    /// Turns the alerts about finished runs on or off.
    func tellMe(_ wanted: Bool) async {
        if wanted, await alerts.permission() == .unasked {
            notice = Notice(text: "Click Allow in macOS's question at the top right", passed: true, route: nil, opensSettings: true, waits: true)
        }
        switch await alerts.turn(wanted) {
        case .on: saysAlertsAreOn()
        case .off: break
        case .declined: notice = nil
        case .blocked: saysAlertsAreBlocked()
        }
    }
    /// Coming back to Mergrove may mean coming back from System Settings.
    func checkAlerts() async { if await alerts.check() { saysAlertsAreOn() } }
    private func saysAlertsAreOn() { say("Keep Mergrove open to hear about finished runs while you're in another app") }
    private func saysAlertsAreBlocked() { notice = Notice(text: "macOS blocks Mergrove's alerts. Click here to allow them", passed: false, route: nil, opensSettings: true) }
    /// What a new version brings, on its release page in here. Without a login that is GitHub's own page.
    func showNews(of update: Update) async {
        if let number = try? await github().releaseNumber(Updater.repo, tag: update.tag) { open(.release(Updater.repo, number)) }
        else { NSWorkspace.shared.open(update.web) }
    }
    /// Opens what an alert was about.
    func openRun(_ run: Int, of repo: String) {
        let route = Route.run(repo, run)
        if notice?.route == route { notice = nil }
        open(route)
    }

    // MARK: Keeping up to date

    func start() async { await watcher.start() }
    /// Looks for new versions of Mergrove for as long as it's open.
    func keepUpdated() async {
        guard !demo else { return }
        updater.arrive()
        if installsUpdates { await updater.check(quietly: true); await updater.install(); NSLog("%@", notice?.text ?? "Nothing new") }
        await updater.keepLooking()
    }
    /// Asks GitHub again for everything on screen: the open page as well as the cards and lists.
    func refresh() { watcher.refresh(); edits += 1 }
    func loadCounts() { watcher.refreshDetails = true }
    func showMore(_ list: WritableKeyPath<HomeSize, Int>) {
        homeSize[keyPath: list] = homeSize[keyPath: list] < 50 ? 50 : HomeSize.most
        watcher.refreshInbox = true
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
        watcher.refreshDetails = true
        watcher.refreshInbox = true
        return nil
    }
    func rerun(_ repo: String, _ run: Int) async -> String? {
        if let problem = await apply(.rerunFailed(repo, run)) { return problem }
        say("Running the failed jobs again", route: .run(repo, run))
        // It takes GitHub a moment to show the run as started.
        Task {
            for _ in 0..<3 {
                try? await Task.sleep(for: .seconds(2.5))
                watcher.check(repo)
                edits += 1
            }
        }
        return nil
    }

    // MARK: Who it all belongs to

    func signOut() { account.signOut(); forget() }
    func connected(_ client: GitHubClient) {
        self.client = client
        account.tried(nil)
        // Not animated: together with the toolbar changing, the window sometimes kept showing the spinner.
        ready = true
    }
    /// The login ended, which is the one failure worth showing now.
    func disconnected(_ asker: Asker) {
        failures = failures.filter { $0.key == asker }
        client = nil
        ready = false
        account.ended()
    }
    private func startOver(_ problem: String?) {
        client = nil
        ready = false
        failures = [:]
        // The new login may see more than the old one.
        if !demo { defaults.removeObject(forKey: "hoursCounted") }
        watcher.startOver()
        if let problem { say(problem, passed: false) }
    }

    /// Pins and unsent comments belong to one person. Someone else starts with their own.
    private func know(_ login: String) {
        account.name = login
        guard !demo, testPins == nil else { return }
        if let last = defaults.string(forKey: "account"), last != login {
            forget()
            account.name = login
            // Put aside, not thrown away: they are back when the first person signs in again.
            defaults.set(defaults.object(forKey: "pins"), forKey: "pins of \(last)")
            defaults.set(defaults.object(forKey: "pins of \(login)"), forKey: "pins")
        }
        defaults.set(login, forKey: "account")
    }
    private func forget() {
        repos = [:]; order = []; sharedOrder = []; pinned = []; inbox = []; opened = nil; inboxPages = 1; inboxHasMore = false; waiting = Listing(); mine = Listing(); homeSize = HomeSize(); homeLoaded = HomeSize(); seen = [:]; kept = [:]; drafts = [:]
        path = []; page = .home; search = ""; selected = nil; notice = nil; editingPins = false; chosenPin = nil; downloads.stopAll()
        listsLoaded = false; reposLoaded = false; account.name = nil; watcher.forget(); alerts.clear()
        if !demo { defaults.removeObject(forKey: "hours"); defaults.removeObject(forKey: "hoursCounted") }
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
        order.contains(id) || Repo(id: id).owner == account.name ? .yours : repos[id].flatMap(original) != nil ? .copy : .theirs
    }
    private func pinsChanged() {
        // Nobody asks about an unpinned one any more, so nothing would clear its failure.
        failures = failures.filter { if case .runs(let id) = $0.key { pinned.contains(id) } else { true } }
        watcher.pinsChanged()
        if !demo, testPins == nil { defaults.set(pinned, forKey: "pins") }
    }

    // MARK: Answers

    /// For questions that only one page asks.
    func github() throws -> GitHubClient {
        guard let client else { throw demo ? GitHubError.sample : GitHubError.offline }
        return client
    }
    /// What the sample has for one of the keys that answers are kept under.
    func samplePage(_ key: String) -> (any Sendable)? {
        let parts = key.split(separator: "/")
        return DemoPages.page(key, live: parts.count > 2 ? repos["\(parts[1])/\(parts[2])"]?.run : nil)
    }
    /// What you did in a repository. The Shared list wants many of these at once, so one is good for ten minutes, or until you refresh.
    func part(_ id: String) async throws -> Contribution {
        let known = kept["part/\(id)"] as? Contribution, edits = edits
        if let known, !known.isCounting, let asked = partsAsked[id], asked.edits == edits, asked.date > .now - 600 { return known }
        let part = try await github().contribution(id, after: known)
        partsAsked[id] = (.now, edits)
        return part
    }
    /// Everybody's weeks. In a large repository that is a lot to ask for, so one is good for ten minutes as well.
    func team(_ id: String) async throws -> Team {
        let key = "team/\(id)", known = kept[key] as? Team, edits = edits
        if let known, !known.isCounting, let asked = partsAsked[key], asked.edits == edits, asked.date > .now - 600 { return known }
        do {
            let team = try await github().team(id, after: known)
            partsAsked[key] = (.now, edits)
            return team
        } catch let error as GitHubError where error.isRefusal { return Team() }
    }
    /// For the column beside a readme. The People tab starts with the same answers.
    func about(_ id: String) async throws -> About {
        let client = try github(), canWrite = repos[id]?.canWrite == true, canManage = repos[id]?.canManage == true
        async let facts = client.about(id)
        // The column is worth showing without them, and GitHub refuses to count for the biggest repositories.
        async let people = try? client.contributors(id)
        async let access: Access? = { if canWrite { try? await client.access(id, manages: canManage) } else { nil } }()
        var about = try await facts
        let (found, members) = await (people, access)
        guard self.client === client else { throw CancellationError() }
        if let found { about.contributors = found.items; about.hasMoreContributors = found.hasMore; if known("contributors/\(id)") < found.count { kept["contributors/\(id)"] = found } }
        if let members { about.members = members.members; kept["access/\(id)"] = members }
        return about
    }
    /// When you code. GitHub takes a while to list a year of commits, so the 24 numbers are kept on this Mac and counted again a day later.
    func hours() async throws -> [Int] {
        if let known = defaults.array(forKey: "hours") as? [Int], known.count == 24, let counted = defaults.object(forKey: "hoursCounted") as? Date, abs(counted.timeIntervalSinceNow) < 86_400 { return known }
        let client = try github(), hours = try await client.hours()
        // Not if somebody else signed in meanwhile.
        guard self.client === client else { throw CancellationError() }
        defaults.set(hours, forKey: "hours"); defaults.set(Date.now, forKey: "hoursCounted")
        return hours
    }
    /// How many rows a list had when it was last on screen.
    func known(_ key: String) -> Int { (kept[key] as? any Counted)?.count ?? 0 }
    /// Kept, so that the list opens at once the next time.
    func branches(_ repo: String) async throws -> Branches {
        if demo { return DemoPages.branches(repo) }
        let found = try await github().branches(repo)
        kept["branches/\(repo)"] = found
        return found
    }
    func download(_ file: Artifact, from repo: String) {
        do { downloads.start(file, from: repo, try github()) }
        catch { say((error as? GitHubError)?.message ?? "That didn't work", passed: false) }
    }

    var savedPins: [String]? { testPins ?? defaults.stringArray(forKey: "pins") }
    /// The first answer after starting. False when somebody else signed in, whose pins are different ones.
    func open(_ answer: API.Opening, pins: [String]) -> Bool {
        know(answer.login)
        guard savedPins == pins else { return false }
        take(answer.nodes)
        pinned = pins
        return true
    }
    /// Your repositories, and other people's that you can work on.
    func take(_ mine: Repositories, shared: Repositories) {
        know(mine.login)
        take(mine.nodes + shared.nodes)
        order = mine.nodes.map(\.nameWithOwner)
        sharedOrder = shared.nodes.map(\.nameWithOwner)
        reposLoaded = true
        guard !ready else { return }
        pinned = savedPins ?? (mine.pins.isEmpty ? Array(order.prefix(6)) : mine.pins)
    }
    func take(_ nodes: [API.Node]) { for node in nodes { merge(node) } }
    private func merge(_ node: API.Node) {
        var repo = repos[node.nameWithOwner] ?? Repo(id: node.nameWithOwner)
        repo.about = node.description
        repo.language = node.primaryLanguage?.name
        repo.isPrivate = node.isPrivate
        repo.canWrite = API.Node.canWrite(node.viewerPermission)
        repo.canManage = node.viewerPermission == "ADMIN"
        if let picture = node.owner?.avatarUrl { repo.ownerPicture = picture }
        if let type = node.owner?.__typename { repo.ownerIsOrganization = type == "Organization" }
        repo.pushed = node.pushedAt
        repo.stars = node.stargazerCount ?? repo.stars
        repo.parent = node.parent?.nameWithOwner
        if let branch = node.defaultBranchRef {
            repo.defaultBranch = branch.name
            if let commit = branch.target?.messageHeadline, !commit.isEmpty { repo.commit = commit }
        }
        if let count = node.pullRequests { repo.pullRequests = count.totalCount }
        if let count = node.issues { repo.issues = count.totalCount }
        repos[repo.id] = repo
    }
    /// What a pin shows about its latest run. Without one, there is none, or GitHub doesn't let you see it.
    func take(_ run: Run?, of id: String) {
        var repo = repos[id] ?? Repo(id: id)
        repo.run = run
        repo.checked = true
        withAnimation(.smooth) { repos[id] = repo }
    }
    /// The inbox and the lists on Home.
    func take(_ new: [InboxItem], _ latest: [InboxItem], _ lists: API.Home, asked: Date, size: HomeSize) {
        withAnimation(.smooth) {
            inboxDate = asked
            listsLoaded = true
            inboxIsFull = new.count == 50
            if inboxPages == 1 { inboxHasMore = latest.count == 50 }
            let known = Set(new.map(\.id))
            take(new + latest.filter { !known.contains($0.id) })
            homeLoaded = size
            mine = API.Home.list(lists.mine)
            waiting = API.Home.list(lists.review, lists.assigned)
        }
    }
    /// Takes the unread and the latest notifications. The ones before them stay, as read.
    func take(_ items: [InboxItem]) {
        // Something you read that has a newer date has news.
        for item in items { if let read = seen[item.id], item.date > read { seen[item.id] = nil } }
        let ids = Set(items.map(\.id))
        inbox = items + inbox.filter { !ids.contains($0.id) }.map { item in
            var older = item
            // With more unread than fit in one answer, it may still be one of them.
            if !inboxIsFull { older.isRead = true }
            return older
        }
    }

    // MARK: News

    func announce(_ id: String, _ runs: [Run]) {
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
        Task { if await !alerts.tell(Alert(title: name, text: text, repo: id, run: run.id)) { saysAlertsAreBlocked() } }
    }
    func clearNotice() {
        // Something to click needs more time than something to read.
        if let notice, !notice.waits, Date.now.timeIntervalSince(notice.at) > (notice.opensSettings || notice.offersUpdate ? 20 : 7) { self.notice = nil }
    }
}
