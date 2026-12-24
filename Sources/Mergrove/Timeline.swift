import Foundation

struct Tag: Hashable, Sendable { let name: String, hex: UInt32 }

struct Commit: Identifiable, Equatable, Sendable {
    let id: String, headline: String
    let author: Person?
    /// The name in the commit itself, for people without an account.
    let name: String
    let date: Date
    var checks: Phase?
    var short: String { String(id.prefix(7)) }
}

struct Reviewer: Identifiable, Equatable, Sendable {
    enum State: Sendable { case asked, approved, changesRequested, commented, dismissed }
    let person: Person, state: State
    var id: String { person.login }
}

/// Where the reviews of a pull request stand.
enum ReviewState: Sendable { case none, needed, approved, changesRequested }

struct LinkedThread: Identifiable, Equatable, Sendable {
    let repo: String, number: Int, title: String, isPullRequest: Bool, state: ThreadState
    var id: String { "\(repo)#\(number)" }
}

/// Something that happened between the comments: a push, a label, a review request.
struct Event: Identifiable, Equatable, Sendable {
    enum Word: Equatable, Sendable { case plain(String), strong(String), code(String) }
    let id: String
    var actor: Person?
    var date: Date
    let symbol: String
    var words: [Word]
    var tags: [Tag] = []
    var commits: [Commit] = []
    var route: Route?
    var tone = Tone.quiet
    enum Tone: Sendable { case quiet, good, merged, bad }
}

/// The conversation in order: what people wrote, and what happened in between.
enum Entry: Identifiable, Equatable, Sendable {
    case remark(Remark), event(Event)
    var id: String { switch self { case .remark(let r): r.id; case .event(let e): e.id } }
    var date: Date { switch self { case .remark(let r): r.date; case .event(let e): e.date } }
    var isRemark: Bool { if case .remark = self { true } else { false } }
}

extension API {
    struct Label: Decodable, Sendable {
        let name: String, color: String
        var model: Tag { Tag(name: name, hex: UInt32(color, radix: 16) ?? 0x888888) }
    }
    /// A person, a bot or a team.
    struct Party: Decodable, Sendable {
        let login: String?, name: String?, avatarUrl: String?
        var model: Person? { (login ?? name).map { Person(login: $0, avatar: avatarUrl.flatMap(URL.init)) } }
    }
    struct CommitInfo: Decodable, Sendable {
        struct Author: Decodable, Sendable { let name: String?, user: Actor? }
        struct Rollup: Decodable, Sendable { let state: String }
        let oid: String, messageHeadline: String, committedDate: Date, author: Author?, statusCheckRollup: Rollup?
        var model: Commit {
            Commit(id: oid, headline: messageHeadline, author: author?.user?.model, name: author?.name ?? "Someone", date: committedDate, checks: statusCheckRollup.map { Phase(rollup: $0.state) })
        }
    }
    struct Place: Decodable, Sendable {
        struct Repository: Decodable, Sendable { let nameWithOwner: String }
        let __typename: String?, number: Int?, title: String?, state: String?, repository: Repository?, oid: String?
        func model(isPullRequest: Bool) -> LinkedThread? {
            guard let number, let title, let repository else { return nil }
            return LinkedThread(repo: repository.nameWithOwner, number: number, title: title, isPullRequest: isPullRequest, state: ThreadState(state ?? "OPEN", isDraft: nil))
        }
    }

    struct Happening: Decodable, Sendable {
        struct Oid: Decodable, Sendable { let oid: String, messageHeadline: String? }
        struct Review: Decodable, Sendable { let author: Actor? }
        let __typename: String, id: String?, createdAt: Date?, actor: Actor?
        let label: Label?, assignee: Party?, requestedReviewer: Party?, review: Review?
        let previousTitle: String?, currentTitle: String?, stateReason: String?, closer: Place?, source: Place?, subject: Place?
        let commit: Oid?, beforeCommit: Oid?, afterCommit: Oid?, commitRepository: Place.Repository?
        let milestoneTitle: String?, mergeRefName: String?, previousRefName: String?, currentRefName: String?
    }

    /// Turns GitHub's list into lines worth reading, joining runs of the same thing into one.
    static func events(_ list: [Happening], commits: [Commit], repo: String, created: Date) -> [Event] {
        let known = Dictionary(commits.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [Event] = [], last = created, previous = "", names: [String] = [], times = 1, merged = false

        for item in list {
            let kind = item.__typename
            // A commit's own date can be long before it was pushed; the list's order says when it arrived.
            let date = max(item.createdAt ?? last, last)
            last = date
            let actor = item.actor?.model
            // Labels and review requests made in one go are one line. So are force-pushes with nothing said in between.
            let gap = date.timeIntervalSince(out.last?.date ?? .distantPast)
            let joins = kind == previous && out.last?.actor?.login == actor?.login && (kind == "HeadRefForcePushedEvent" || gap < (kind.contains("Label") ? 90 : 3600))
            defer { previous = kind }

            func add(_ symbol: String, _ words: [Event.Word], tags: [Tag] = [], commits: [Commit] = [], route: Route? = nil, tone: Event.Tone = .quiet, by person: Person? = nil) {
                out.append(Event(id: item.id ?? "\(kind) \(out.count)", actor: person ?? actor, date: date, symbol: symbol, words: words, tags: tags, commits: commits, route: route, tone: tone))
            }
            func person(_ party: Party?) -> String { party?.model?.login ?? "someone" }

            switch kind {
            case "PullRequestCommit":
                guard let oid = item.commit?.oid, let commit = known[oid] else { continue }
                if previous == kind, let i = out.indices.last, out[i].actor?.login == commit.author?.login {
                    out[i].commits.append(commit)
                    out[i].words = [.plain("added \(out[i].commits.count) commits")]
                } else { add("smallcircle.filled.circle", [.plain("added a commit")], commits: [commit], by: commit.author ?? Person(login: commit.name, avatar: nil)) }
            case "LabeledEvent", "UnlabeledEvent":
                guard let tag = item.label?.model else { continue }
                let verb = kind == "LabeledEvent" ? "added" : "removed"
                if joins, let i = out.indices.last { out[i].tags.append(tag); out[i].words = [.plain("\(verb) the labels")] }
                else { add("tag", [.plain("\(verb) the label")], tags: [tag]) }
            case "ReviewRequestedEvent":
                let name = person(item.requestedReviewer)
                if joins, let i = out.indices.last {
                    if !names.contains(name) { names.append(name) }
                    out[i].words = [.plain("asked "), .strong(names.formatted(.list(type: .and).locale(Locale(identifier: "en")))), .plain(" for a review")]
                } else { names = [name]; add("eye", [.plain("asked "), .strong(name), .plain(" for a review")]) }
            case "ReviewRequestRemovedEvent": add("eye.slash", [.plain("no longer needs a review from "), .strong(person(item.requestedReviewer))])
            case "ReviewDismissedEvent": add("eye.slash", [.plain("dismissed the review by "), .strong(item.review?.author?.login ?? "someone")])
            case "AssignedEvent": add("person", [.plain("assigned this to "), .strong(person(item.assignee))])
            case "UnassignedEvent": add("person", [.plain("unassigned "), .strong(person(item.assignee))])
            case "RenamedTitleEvent": add("pencil", [.plain("renamed this from "), .strong(item.previousTitle ?? ""), .plain(" to "), .strong(item.currentTitle ?? "")])
            case "HeadRefForcePushedEvent":
                let route = item.afterCommit.map { Route.commit(repo, $0.oid) }
                if joins, let i = out.indices.last { times += 1; out[i].words = [.plain("force-pushed the branch \(times) times, now at "), .code(String(item.afterCommit?.oid.prefix(7) ?? ""))]; out[i].route = route; out[i].date = date }
                else { times = 1; add("arrow.up", [.plain("force-pushed the branch, now at "), .code(String(item.afterCommit?.oid.prefix(7) ?? ""))], route: route) }
            case "HeadRefDeletedEvent": add("trash", [.plain("deleted the branch")])
            case "HeadRefRestoredEvent": add("arrow.uturn.backward", [.plain("restored the branch")])
            case "BaseRefChangedEvent": add("arrow.triangle.branch", [.plain("changed the base from "), .code(item.previousRefName ?? ""), .plain(" to "), .code(item.currentRefName ?? "")])
            case "ReadyForReviewEvent": add("eye", [.plain("marked this as ready for review")])
            case "ConvertToDraftEvent": add("pencil.line", [.plain("turned this into a draft")])
            case "AutoMergeEnabledEvent": add("arrow.triangle.merge", [.plain("turned on auto-merge")])
            case "AutoMergeDisabledEvent": add("arrow.triangle.merge", [.plain("turned off auto-merge")])
            case "MergedEvent":
                merged = true
                add("arrow.triangle.merge", [.plain("merged this into "), .code(item.mergeRefName ?? "")], route: item.commit.map { .commit(repo, $0.oid) }, tone: .merged)
            case "ClosedEvent":
                // Merging closes too, and saying both is once too often.
                if merged { continue }
                let reason = item.stateReason == "NOT_PLANNED" ? " as not planned" : item.stateReason == "DUPLICATE" ? " as a duplicate" : item.stateReason == "COMPLETED" ? " as completed" : ""
                let done = item.stateReason == "COMPLETED"
                if let closer = item.closer?.model(isPullRequest: true) {
                    add("checkmark", [.plain("closed this with "), .strong(name(closer, from: repo))], route: .thread(closer.repo, closer.number), tone: .good)
                } else if let oid = item.closer?.oid { add("checkmark", [.plain("closed this in "), .code(String(oid.prefix(7)))], route: .commit(repo, oid), tone: .good) }
                else { add(done ? "checkmark" : "xmark", [.plain("closed this\(reason)")], tone: done ? .good : .bad) }
            case "ReopenedEvent": add("arrow.counterclockwise", [.plain("reopened this")], tone: .good)
            case "CrossReferencedEvent", "ConnectedEvent":
                let place = item.source ?? item.subject
                guard let other = place?.model(isPullRequest: place?.__typename == "PullRequest") else { continue }
                add("link", [.plain(kind == "ConnectedEvent" ? "linked " : "mentioned this in "), .strong(name(other, from: repo)), .plain(" \(other.title)")], route: .thread(other.repo, other.number))
            case "ReferencedEvent":
                guard let commit = item.commit else { continue }
                add("link", [.plain("mentioned this in "), .code(String(commit.oid.prefix(7))), .plain(" \(commit.messageHeadline ?? "")")], route: .commit(item.commitRepository?.nameWithOwner ?? repo, commit.oid))
            case "MilestonedEvent": add("flag", [.plain("added this to "), .strong(item.milestoneTitle ?? "a milestone")])
            case "DemilestonedEvent": add("flag.slash", [.plain("removed this from "), .strong(item.milestoneTitle ?? "a milestone")])
            case "LockedEvent": add("lock", [.plain("locked this conversation")])
            case "UnlockedEvent": add("lock.open", [.plain("unlocked this conversation")])
            default: break
            }
        }
        return out
    }
    private static func name(_ thread: LinkedThread, from repo: String) -> String { thread.repo == repo ? "#\(thread.number)" : "\(thread.repo)#\(thread.number)" }

    // MARK: What to ask for

    private static func on(_ type: String, _ fields: String = "") -> String { "... on \(type){id createdAt actor{...A} \(fields)}" }
    private static let who = "{... on User{login avatarUrl(size:64)} ... on Bot{login avatarUrl(size:64)} ... on Mannequin{login} ... on Organization{login}}"
    static let reviewer = "{... on User{login avatarUrl(size:64)} ... on Bot{login avatarUrl(size:64)} ... on Mannequin{login} ... on Team{name}}"
    private static let place = "{__typename ... on PullRequest{number title repository{nameWithOwner}} ... on Issue{number title repository{nameWithOwner}}}"
    private static let anywhere = [
        on("LabeledEvent", "label{name color}"), on("UnlabeledEvent", "label{name color}"), on("AssignedEvent", "assignee\(who)"), on("UnassignedEvent", "assignee\(who)"),
        on("RenamedTitleEvent", "previousTitle currentTitle"), on("ReopenedEvent"), on("CrossReferencedEvent", "source\(place)"), on("ConnectedEvent", "subject\(place)"),
        on("ReferencedEvent", "commit{oid messageHeadline} commitRepository{nameWithOwner}"), on("MilestonedEvent", "milestoneTitle"), on("DemilestonedEvent", "milestoneTitle"),
        on("LockedEvent"), on("UnlockedEvent"),
        // Not shown from here, but their dates place the commits, which have none that can be trusted.
        "... on IssueComment{id createdAt}",
    ]
    private static let closed = "closer{__typename ... on PullRequest{number title repository{nameWithOwner}} ... on Commit{oid}}"
    /// GitHub gives every closed pull request the reason "completed", even one that was turned down, so only issues are asked for theirs.
    private static let onIssues = [on("ClosedEvent", "stateReason \(closed)")]
    private static let onPulls = [
        on("ClosedEvent", closed),
        "... on PullRequestCommit{id commit{oid}}", "... on PullRequestReview{id createdAt}",
        on("ReviewRequestedEvent", "requestedReviewer\(reviewer)"), on("ReviewRequestRemovedEvent", "requestedReviewer\(reviewer)"), on("ReviewDismissedEvent", "review{author{...A}}"),
        on("MergedEvent", "mergeRefName commit{oid}"), on("HeadRefForcePushedEvent", "beforeCommit{oid} afterCommit{oid}"), on("HeadRefDeletedEvent"), on("HeadRefRestoredEvent"),
        on("BaseRefChangedEvent", "previousRefName currentRefName"), on("ReadyForReviewEvent"), on("ConvertToDraftEvent"), on("AutoMergeEnabledEvent"), on("AutoMergeDisabledEvent"),
    ]
    static func timeline(pull: Bool) -> String {
        let parts = anywhere + (pull ? onPulls : onIssues)
        let types = parts.compactMap { part in
            part.firstMatch(of: /on (\w+)\{/).map { match in
                match.output.1.replacing(/(?<small>[a-z])(?<big>[A-Z])/) { "\($0.output.small)_\($0.output.big)" }.uppercased()
            }
        }
        return "timelineItems(last:100,itemTypes:[\(types.joined(separator: ","))]){pageInfo{hasPreviousPage} nodes{__typename \(parts.joined(separator: " "))}}"
    }

    /// One commit with its files, from the REST address.
    struct FullCommit: Decodable, Sendable {
        struct Inner: Decodable, Sendable { struct Author: Decodable, Sendable { let name: String, date: Date }; let message: String, author: Author }
        struct Stats: Decodable, Sendable { let additions: Int, deletions: Int }
        let sha: String, commit: Inner, author: Actor?, stats: Stats?, files: [File]?
    }
}
