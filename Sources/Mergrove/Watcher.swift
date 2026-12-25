import AppKit

/// Asks GitHub again and again, so that what the store holds stays true.
@MainActor
final class Watcher {
    /// Something changed, so the next round doesn't wait for its time.
    var refreshDetails = false, refreshList = false, refreshInbox = false
    private unowned let store: Store
    private var nextCheck: [String: Date] = [:]
    /// What the last look at each pinned repository's runs found: the newest one, and those that weren't finished.
    private var looked: [String: (newest: Int, open: Set<Int>)] = [:]
    /// GitHub has a limit, and wants no questions before this.
    private var pausedUntil = Date.distantPast
    private let demoRuns: [String: DemoRun]

    init(_ store: Store) {
        self.store = store
        demoRuns = store.demo ? DemoFeed.runs(.now) : [:]
    }

    func refresh() {
        nextCheck = [:]
        refreshDetails = true
        refreshList = true
        refreshInbox = true
        pausedUntil = .distantPast
    }
    /// Looks at a repository's runs right away instead of when it is due.
    func check(_ repo: String) { nextCheck[repo] = nil }
    /// Pinned again later, what finished in between isn't news.
    func pinsChanged() {
        looked = looked.filter { store.isPinned($0.key) }
        refreshDetails = true
    }
    func startOver() { pausedUntil = .distantPast }
    func forget() { nextCheck = [:]; looked = [:] }

    func start() async {
        if store.demo {
            while !Task.isCancelled { stepDemo(); store.clearNotice(); try? await Task.sleep(for: .seconds(1)) }
            return
        }
        if !store.ready { await connect() }
        guard store.ready, !Task.isCancelled else { return }
        async let runs: Void = watchRuns()
        async let details: Void = watchDetails()
        async let list: Void = watchList()
        async let inbox: Void = watchInbox()
        _ = await (runs, details, list, inbox)
    }

    private func connect() async {
        let account = store.account
        var made: GitHubClient?
        while !Task.isCancelled, !store.ready, account.access != Account.Access.none {
            await attempt(.connection) {
                let client: GitHubClient
                if let made { client = made } else { client = try await account.client() }
                made = client
                try await self.open(client)
                self.store.connected(client)
            }
            guard !Task.isCancelled, !store.ready else { return }
            let problem = store.failures[.connection]?.error
            account.tried(problem)
            // Asking the Keychain again and again could mean a password window every few seconds.
            if problem == .loginEnded { return }
            if problem == .signedOut { made = nil }
            try? await Task.sleep(for: .seconds(5))
        }
        if !Task.isCancelled, !store.ready { account.tried(nil) }
    }

    /// With pins from last time Home can open right away, and the long lists come while you look at it.
    private func open(_ client: GitHubClient) async throws {
        let began = store.account.session
        if let pins = store.savedPins {
            let answer = try await client.opening(pins)
            guard store.account.session == began else { throw CancellationError() }
            if store.open(answer, pins: pins) { refreshList = true; return }
        }
        try await loadList(client)
    }

    /// Runs one piece of work, keeping what is already on screen if GitHub can't answer.
    @discardableResult
    private func attempt(_ asker: Asker, _ work: () async throws -> Void) async -> Bool {
        guard Date.now >= pausedUntil else { return false }
        do { try await work(); store.answered(asker); return true }
        catch _ where Task.isCancelled {}
        catch let error as GitHubError {
            store.failed(asker, error)
            if error == .loginEnded, store.ready { store.disconnected(asker) }
            if case .limited(let until) = error { pausedUntil = until }
        }
        catch is CancellationError {}
        catch { store.failed(asker, .unreadable) }
        return false
    }
    /// How old a list may get before it is asked for again. Sooner when the last try failed.
    private func patience(_ seconds: Double, failed: Bool) -> Double { failed ? 15 * store.pace : seconds }
    private var visible: Bool { NSApplication.shared.occlusionState.contains(.visible) }

    // MARK: Runs

    private func watchRuns() async {
        while !Task.isCancelled {
            let due = store.pinned.filter { (nextCheck[$0] ?? .distantPast) <= .now }
            await withTaskGroup(of: Void.self) { group in
                for id in due { group.addTask { await self.attempt(.runs(id)) { try await self.checkRuns(id) } } }
            }
            // A failed check waits as long as a quiet one instead of retrying every second.
            for id in due where (nextCheck[id] ?? .distantPast) <= .now { nextCheck[id] = .now + 20 * store.pace }
            store.clearNotice()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    func checkRuns(_ id: String) async throws {
        guard let client = store.client else { return }
        let answer: API.Runs
        do { answer = try await client.get("repos/\(id)/actions/runs?per_page=20") }
        catch GitHubError.server(403), GitHubError.server(404) {
            // One repository that is gone or off limits shouldn't look like GitHub being down.
            store.take(store.repos[id]?.run, of: id)
            return
        }
        // Just pinned, or somebody else's pin: which run matters depends on the main branch.
        if store.repos[id]?.defaultBranch == nil, store.repos[id]?.checked != true, let found = try? await client.opening([id]) { store.take(found.nodes) }
        let before = store.repos[id]?.run
        var run: Run?
        if let chosen = API.pick(answer.workflowRuns, defaultBranch: store.repos[id]?.defaultBranch) {
            let unchanged = before?.id == chosen.id && before?.phase == chosen.phase && !chosen.phase.isActive
            run = unchanged ? before : chosen.model(jobs: try await client.jobs(id, chosen.id), typical: chosen.phase.isActive ? await client.usualLength(id, chosen.workflowId) : nil)
        }
        store.take(run, of: id)
        store.announce(id, ended(in: answer.workflowRuns, of: id))
        nextCheck[id] = .now + (run?.phase.isActive == true ? (visible ? 5 : 15) : (visible ? 20 : 60)) * store.pace
    }

    /// The runs that finished since the last look, also short ones that were never seen running. The first look only takes note.
    private func ended(in runs: [API.WorkflowRun], of id: String) -> [Run] {
        let last = looked[id]
        looked[id] = (max(last?.newest ?? 0, runs.map(\.id).max() ?? 0), Set(runs.filter { $0.phase.isActive || $0.phase == .blocked }.map(\.id)))
        guard let last else { return [] }
        return runs.filter { [.passed, .failed, .cancelled].contains($0.phase) && ($0.id > last.newest || last.open.contains($0.id)) }.map { $0.model() }
    }

    func stepDemo() {
        for (id, script) in demoRuns {
            let before = store.repos[id]?.run, run = script.run(at: .now)
            if before != run { store.take(run, of: id) }
            if let before, before.phase.isActive, !run.phase.isActive { store.announce(id, [run]) }
        }
    }

    // MARK: Lists

    private func watchDetails() async {
        var last = Date.distantPast, failed = false
        while !Task.isCancelled {
            if refreshDetails || Date.now.timeIntervalSince(last) > patience(visible ? 60 : 300, failed: failed) {
                refreshDetails = false
                last = .now
                failed = await !attempt(.details) { try await self.loadDetails() }
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }
    private func watchList() async {
        var last = Date.now, failed = false
        while !Task.isCancelled {
            if refreshList || Date.now.timeIntervalSince(last) > patience(600, failed: failed), let client = store.client {
                refreshList = false
                last = .now
                failed = await !attempt(.list) { try await self.loadList(client) }
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }
    private func loadList(_ client: GitHubClient) async throws {
        async let own = client.repositories(["OWNER"])
        async let others = client.repositories(["COLLABORATOR", "ORGANIZATION_MEMBER"])
        let began = store.account.session
        let (mine, shared) = try await (own, others)
        guard store.account.session == began else { throw CancellationError() }
        store.take(mine, shared: shared)
    }
    private func loadDetails() async throws {
        // Open pages show counts and need to know what you may do there, pinned or not.
        let ids = Array(Set(store.pinned + store.path.map(\.repo))).sorted()
        guard let client = store.client, !ids.isEmpty else { return }
        let (text, variables) = API.details(ids)
        let answer: [String: API.Node?] = try await client.query(text, variables)
        guard store.client === client else { return }
        store.take(answer.values.compactMap(\.self))
    }

    private func watchInbox() async {
        var last = Date.distantPast, failed = false
        while !Task.isCancelled {
            guard refreshInbox || Date.now.timeIntervalSince(last) > patience(visible ? 60 : 300, failed: failed) else { try? await Task.sleep(for: .seconds(1)); continue }
            refreshInbox = false
            last = .now
            failed = await !attempt(.inbox) {
                guard let client = self.store.client else { return }
                let asked = Date.now, size = self.store.homeSize
                async let unread = client.notifications()
                async let all = client.notifications(all: 1)
                async let home: API.Home = client.query(API.home, ["mine": size.mine, "waiting": size.waiting])
                let (new, latest, lists) = try await (unread, all, home)
                guard self.store.client === client else { return }
                self.store.take(new, latest, lists, asked: asked, size: size)
            }
        }
    }
}
