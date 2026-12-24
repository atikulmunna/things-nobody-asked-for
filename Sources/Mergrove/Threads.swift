import Foundation

/// Queries and answers for issues, pull requests, files and releases.
extension API {
    struct Actor: Decodable, Sendable {
        let login: String, avatarUrl: String?
        var model: Person { Person(login: login, avatar: avatarUrl.flatMap(URL.init)) }
    }
    struct Total: Decodable, Sendable { let totalCount: Int }
    struct Nodes<T: Decodable & Sendable>: Decodable, Sendable {
        /// Lists that are read from the start have a next page, those read from the end a previous one.
        struct PageInfo: Decodable, Sendable { let hasNextPage: Bool?, endCursor: String?, hasPreviousPage: Bool?, startCursor: String? }
        let nodes: [T]
        var totalCount: Int?, pageInfo: PageInfo?
        var next: String? { pageInfo?.hasNextPage == true ? pageInfo?.endCursor : nil }
        var previous: String? { pageInfo?.hasPreviousPage == true ? pageInfo?.startCursor : nil }
    }

    struct Item: Decodable, Sendable {
        struct Repository: Decodable, Sendable { let nameWithOwner: String }
        struct Head: Decodable, Sendable { struct Commit: Decodable, Sendable { struct Rollup: Decodable, Sendable { let state: String }; let statusCheckRollup: Rollup? }; let commit: Commit }
        struct Review: Decodable, Sendable { let state: String }
        let number: Int, title: String, state: String, isDraft: Bool?, createdAt: Date, updatedAt: Date
        let repository: Repository, author: Actor?, comments: Total, commits: Nodes<Head>?, labels: Nodes<Label>?
        let additions: Int?, deletions: Int?, reviewDecision: String?, latestReviews: Nodes<Review>?

        var model: ThreadSummary {
            ThreadSummary(repo: repository.nameWithOwner, number: number, title: title, isPullRequest: commits != nil,
                          state: ThreadState(state, isDraft: isDraft), author: author?.model, comments: comments.totalCount, updated: updatedAt,
                          checks: commits?.nodes.first?.commit.statusCheckRollup.map { Phase(rollup: $0.state) },
                          opened: createdAt, additions: additions ?? 0, deletions: deletions ?? 0, tags: labels?.nodes.map(\.model) ?? [],
                          review: ReviewState(reviewDecision, latest: latestReviews?.nodes.map(\.state) ?? []))
        }
    }
    static let itemFields = """
        fragment P on PullRequest{number title isDraft state createdAt updatedAt repository{nameWithOwner} author{login avatarUrl(size:64)}
        additions deletions reviewDecision latestReviews(first:10){nodes{state}} labels(first:6){nodes{name color}} comments{totalCount} commits(last:1){nodes{commit{statusCheckRollup{state}}}}}
        fragment I on Issue{number title state createdAt updatedAt repository{nameWithOwner} author{login avatarUrl(size:64)} labels(first:6){nodes{name color}} comments{totalCount}}
        """

    struct Home: Decodable, Sendable {
        let mine: Nodes<Item>, review: Nodes<Item>, assigned: Nodes<Item>
        /// One list out of one or more searches, the latest news first.
        static func list(_ parts: Nodes<Item>...) -> Listing<ThreadSummary> {
            var list = Listing<ThreadSummary>()
            list.add(parts.flatMap(\.nodes).map(\.model).sorted { $0.updated > $1.updated }, total: parts.compactMap(\.totalCount).reduce(0, +))
            list.hasMore = parts.contains { $0.pageInfo?.hasNextPage == true }
            return list
        }
    }
    static let home = """
        query($mine:Int!,$waiting:Int!){mine:search(query:"is:open is:pr author:@me archived:false sort:updated-desc",type:ISSUE,first:$mine){totalCount:issueCount pageInfo{hasNextPage} nodes{...P}}
        review:search(query:"is:open is:pr review-requested:@me archived:false sort:updated-desc",type:ISSUE,first:$waiting){totalCount:issueCount pageInfo{hasNextPage} nodes{...P}}
        assigned:search(query:"is:open is:issue assignee:@me archived:false sort:updated-desc",type:ISSUE,first:$waiting){totalCount:issueCount pageInfo{hasNextPage} nodes{...I}}}
        \(itemFields)
        """

    struct Pulls: Decodable, Sendable { struct Body: Decodable, Sendable { let pullRequests: Nodes<Item> }; let repository: Body? }
    static let pulls = """
        query($o:String!,$n:String!,$s:[PullRequestState!],$c:String){repository(owner:$o,name:$n){pullRequests(first:50,after:$c,states:$s,
        orderBy:{field:UPDATED_AT,direction:DESC}){totalCount pageInfo{hasNextPage endCursor} nodes{...P}}}} \(itemFields.components(separatedBy: "fragment I")[0])
        """
    struct Issues: Decodable, Sendable { struct Body: Decodable, Sendable { let issues: Nodes<Item> }; let repository: Body? }
    static let issues = """
        query($o:String!,$n:String!,$s:[IssueState!],$c:String){repository(owner:$o,name:$n){issues(first:50,after:$c,states:$s,
        orderBy:{field:UPDATED_AT,direction:DESC}){totalCount pageInfo{hasNextPage endCursor} nodes{...I}}}} fragment I\(itemFields.components(separatedBy: "fragment I")[1])
        """

    struct ThreadAnswer: Decodable, Sendable {
        struct Body: Decodable, Sendable {
            let issueOrPullRequest: FullThread?, viewerPermission: String?
            let mergeCommitAllowed: Bool, squashMergeAllowed: Bool, rebaseMergeAllowed: Bool

            func model(repo: String, earlier: [FullThread.Comment] = [], checks: [FullThread.Context] = []) -> ThreadDetail? {
                guard var thread = issueOrPullRequest?.model(repo: repo, earlier: earlier, checks: checks) else { return nil }
                thread.mergeMethods = [(mergeCommitAllowed, MergeMethod.merge), (squashMergeAllowed, .squash), (rebaseMergeAllowed, .rebase)].filter(\.0).map(\.1)
                thread.canMerge = thread.isPullRequest && Node.canWrite(viewerPermission) && !thread.mergeMethods.isEmpty && !thread.headCommit.isEmpty
                return thread
            }
        }
        let repository: Body?
    }
    /// The comments before the ones already here.
    struct EarlierAnswer: Decodable, Sendable {
        struct Thread: Decodable, Sendable { let comments: Nodes<FullThread.Comment>? }
        struct Body: Decodable, Sendable { let issueOrPullRequest: Thread? }
        let repository: Body?
    }
    static let earlier = """
        query($o:String!,$n:String!,$k:Int!,$c:String!){repository(owner:$o,name:$n){issueOrPullRequest(number:$k){
        ... on Issue{comments(last:100,before:$c){pageInfo{hasPreviousPage startCursor} nodes{id body createdAt author{...A}}}}
        ... on PullRequest{comments(last:100,before:$c){pageInfo{hasPreviousPage startCursor} nodes{id body createdAt author{...A}}}}}}} fragment A on Actor{login avatarUrl(size:64)}
        """
    /// The checks after the ones already here.
    struct ChecksAnswer: Decodable, Sendable {
        struct Commit: Decodable, Sendable { let statusCheckRollup: FullThread.Head.Commit.Rollup? }
        struct Body: Decodable, Sendable { let object: Commit? }
        let repository: Body?
    }
    static let moreChecks = """
        query($o:String!,$n:String!,$h:GitObjectID!,$c:String!){repository(owner:$o,name:$n){object(oid:$h){... on Commit{statusCheckRollup{contexts(first:100,after:$c){\(checkFields)}}}}}}
        """
    private static let checkFields = """
        pageInfo{hasNextPage endCursor} nodes{
        ... on CheckRun{databaseId name status conclusion startedAt completedAt detailsUrl checkSuite{workflowRun{databaseId workflow{name}}}}
        ... on StatusContext{context state targetUrl}}
        """
    struct FullThread: Decodable, Sendable {
        struct Milestone: Decodable, Sendable { let title: String }
        struct People: Decodable, Sendable { let totalCount: Int, nodes: [Actor] }
        struct Request: Decodable, Sendable { let requestedReviewer: Party? }
        struct Latest: Decodable, Sendable { let state: String, author: Actor? }
        struct Pushed: Decodable, Sendable { struct One: Decodable, Sendable { let commit: CommitInfo }; let totalCount: Int, nodes: [One] }
        struct Comment: Decodable, Sendable { let id: String, body: String, createdAt: Date, diffHunk: String?, author: Actor? }
        struct Review: Decodable, Sendable { let id: String, state: String, body: String, submittedAt: Date?, author: Actor? }
        struct ReviewThread: Decodable, Sendable { let id: String, isResolved: Bool, path: String, comments: Nodes<Comment> }
        struct Head: Decodable, Sendable {
            struct Commit: Decodable, Sendable { struct Rollup: Decodable, Sendable { let contexts: Nodes<Context> }; let statusCheckRollup: Rollup? }
            let commit: Commit
        }
        struct Context: Decodable, Sendable {
            struct Suite: Decodable, Sendable {
                struct Run: Decodable, Sendable { struct Workflow: Decodable, Sendable { let name: String }; let databaseId: Int?, workflow: Workflow? }
                let workflowRun: Run?
            }
            let databaseId: Int?, name: String?, status: String?, conclusion: String?, startedAt: Date?, completedAt: Date?
            let detailsUrl: String?, checkSuite: Suite?, context: String?, state: String?, targetUrl: String?

            var model: Check {
                let phase = state.map { Phase(rollup: $0) } ?? Phase(status: (status ?? "").lowercased(), conclusion: conclusion?.lowercased())
                let length = startedAt.flatMap { start in completedAt.map { $0.timeIntervalSince(start) } }
                return Check(id: databaseId.map(String.init) ?? "status-\(context ?? "")", name: name ?? context ?? "Check",
                             workflow: checkSuite?.workflowRun?.workflow?.name, phase: phase, length: length.flatMap { $0 > 0 ? $0 : nil },
                             run: checkSuite?.workflowRun?.databaseId, url: (detailsUrl ?? targetUrl).flatMap(URL.init))
            }
        }
        let __typename: String, number: Int, title: String, body: String, state: String, isDraft: Bool?, createdAt: Date, author: Actor?
        let labels: Nodes<Label>?, baseRefName: String?, headRefName: String?, additions: Int?, deletions: Int?, changedFiles: Int?, mergeable: String?
        let mergeStateStatus: String?, headRefOid: String?, viewerCanClose: Bool?, viewerCanReopen: Bool?
        let assignees: Nodes<Actor>?, milestone: Milestone?, participants: People?, linked: Nodes<Place>?, reviewDecision: String?
        let reviewRequests: Nodes<Request>?, latestReviews: Nodes<Latest>?, allCommits: Pushed?, timelineItems: Nodes<Happening>?
        let comments: Nodes<Comment>, reviews: Nodes<Review>?, reviewThreads: Nodes<ReviewThread>?, commits: Nodes<Head>?

        var contexts: Nodes<Context>? { commits?.nodes.first?.commit.statusCheckRollup?.contexts }

        func model(repo: String, earlier: [Comment] = [], checks more: [Context] = []) -> ThreadDetail {
            var remarks = (earlier + comments.nodes).map { Remark(id: $0.id, author: $0.author?.model, date: $0.createdAt, body: $0.body) }
            for review in reviews?.nodes ?? [] {
                let verdict: Remark.Verdict? = review.state == "APPROVED" ? .approved : review.state == "CHANGES_REQUESTED" ? .changesRequested : nil
                // A review that only holds line comments has no words of its own.
                guard verdict != nil || !review.body.isEmpty, let date = review.submittedAt else { continue }
                remarks.append(Remark(id: review.id, author: review.author?.model, date: date, body: review.body, verdict: verdict))
            }
            for thread in reviewThreads?.nodes ?? [] {
                guard let first = thread.comments.nodes.first else { continue }
                remarks.append(Remark(id: thread.id, author: first.author?.model, date: first.createdAt, body: first.body, path: thread.path, hunk: first.diffHunk,
                                      replies: thread.comments.nodes.dropFirst().map { Remark(id: $0.id, author: $0.author?.model, date: $0.createdAt, body: $0.body) },
                                      hiddenReplies: max(0, (thread.comments.totalCount ?? 0) - thread.comments.nodes.count), resolved: thread.isResolved))
            }
            let order: [Phase] = [.failed, .running, .waiting, .blocked, .cancelled, .passed, .skipped]
            let checks = ((contexts?.nodes ?? []) + more).map(\.model)
                .sorted { (order.firstIndex(of: $0.phase) ?? 9, $0.name) < (order.firstIndex(of: $1.phase) ?? 9, $1.name) }
            let commits = allCommits?.nodes.map(\.commit.model) ?? []
            var reviewers = (reviewRequests?.nodes ?? []).compactMap { $0.requestedReviewer?.model.map { Reviewer(person: $0, state: .asked) } }
            for review in latestReviews?.nodes ?? [] {
                guard let person = review.author?.model, person.login != author?.login, !reviewers.contains(where: { $0.id == person.login }) else { continue }
                let states: [String: Reviewer.State] = ["APPROVED": .approved, "CHANGES_REQUESTED": .changesRequested, "DISMISSED": .dismissed]
                reviewers.append(Reviewer(person: person, state: states[review.state] ?? .commented))
            }
            let isPull = __typename == "PullRequest"
            return ThreadDetail(repo: repo, number: number, title: title, body: body, isPullRequest: isPull,
                                state: ThreadState(state, isDraft: isDraft), author: author?.model, created: createdAt, tags: labels?.nodes.map(\.model) ?? [],
                                assignees: assignees?.nodes.map(\.model) ?? [], people: participants?.nodes.map(\.model) ?? [], reviewers: reviewers,
                                peopleCount: participants?.totalCount ?? 0, milestone: milestone?.title, linked: linked?.nodes.compactMap { $0.model(isPullRequest: !isPull) } ?? [],
                                review: ReviewState(reviewDecision, latest: latestReviews?.nodes.map(\.state) ?? []), commits: commits, commitCount: allCommits?.totalCount ?? 0,
                                events: API.events(timelineItems?.nodes ?? [], commits: commits, repo: repo, created: createdAt),
                                base: baseRefName ?? "", head: headRefName ?? "", additions: additions ?? 0, deletions: deletions ?? 0,
                                files: changedFiles ?? 0, conflicts: mergeable == "CONFLICTING", headCommit: headRefOid ?? "", mergeStatus: mergeStateStatus ?? "",
                                canClose: viewerCanClose ?? false, canReopen: viewerCanReopen ?? false, remarks: remarks.sorted { $0.date < $1.date }, checks: checks,
                                commentCount: comments.totalCount ?? 0, shownComments: earlier.count + comments.nodes.count, hidden: hidden)
        }
        /// What is left out of the conversation, in words. The newest is always there.
        private var hidden: String? {
            func part<T>(_ list: Nodes<T>?, _ noun: String) -> String? {
                list.flatMap { list in list.totalCount.flatMap { $0 > list.nodes.count ? "\(list.nodes.count) of \($0.formatted()) \(noun)" : nil } }
            }
            let parts = [part(reviews, "reviews"), part(reviewThreads, "discussions about code"),
                         timelineItems?.pageInfo?.hasPreviousPage == true ? "\(timelineItems?.nodes.count ?? 0) other events" : nil].compactMap(\.self)
            return parts.isEmpty ? nil : "Only the newest \(parts.formatted(.list(type: .and).locale(Locale(identifier: "en")))) are shown"
        }
    }
    private static let shared = """
        number title body state createdAt author{...A} viewerCanClose viewerCanReopen labels(first:20){nodes{name color}} assignees(first:10){nodes{...A}}
        milestone{title} participants(first:12){totalCount nodes{...A}}
        """
    private static let linkedPlace = "{nodes{number title state repository{nameWithOwner}}}"
    static let thread = """
        query($o:String!,$n:String!,$k:Int!){repository(owner:$o,name:$n){viewerPermission mergeCommitAllowed squashMergeAllowed rebaseMergeAllowed issueOrPullRequest(number:$k){__typename
        ... on Issue{\(shared) linked:closedByPullRequestsReferences(first:5,includeClosedPrs:true)\(linkedPlace) \(timeline(pull: false)) comments(last:100){totalCount pageInfo{hasPreviousPage startCursor} nodes{id body createdAt author{...A}}}}
        ... on PullRequest{\(shared) isDraft reviewDecision linked:closingIssuesReferences(first:5)\(linkedPlace) \(timeline(pull: true))
        reviewRequests(first:20){nodes{requestedReviewer\(reviewer)}} latestReviews(first:20){nodes{state author{...A}}}
        allCommits:commits(last:100){totalCount nodes{commit{oid messageHeadline committedDate author{name user{...A}} statusCheckRollup{state}}}} baseRefName headRefName additions deletions changedFiles mergeable mergeStateStatus headRefOid
        comments(last:100){totalCount pageInfo{hasPreviousPage startCursor} nodes{id body createdAt author{...A}}} reviews(last:60){totalCount nodes{id state body submittedAt author{...A}}}
        reviewThreads(last:60){totalCount nodes{id isResolved path comments(first:20){totalCount nodes{id body createdAt diffHunk author{...A}}}}}
        commits(last:1){nodes{commit{statusCheckRollup{contexts(first:80){\(checkFields)}}}}}}}}} fragment A on Actor{login avatarUrl(size:64)}
        """

    struct File: Decodable, Sendable {
        let filename: String, previousFilename: String?, additions: Int, deletions: Int, patch: String?
        var model: FileChange {
            FileChange(id: filename, previous: previousFilename, additions: additions, deletions: deletions, lines: patch.map { DiffLine.parse($0, path: filename) } ?? [])
        }
    }
    struct Entry: Decodable, Sendable, Identifiable {
        let name: String, path: String, type: String, size: Int?
        var id: String { path }
        var isFolder: Bool { type == "dir" }
    }
    struct Release: Decodable, Sendable { let name: String?, tagName: String, body: String?, publishedAt: Date?, author: Actor? }
}

extension ReviewState {
    /// GitHub only gives a decision where reviews are required, so otherwise the reviews themselves decide.
    init(_ decision: String?, latest: [String]) {
        self = switch decision {
        case "APPROVED": .approved
        case "CHANGES_REQUESTED": .changesRequested
        case "REVIEW_REQUIRED": .needed
        default: latest.contains("CHANGES_REQUESTED") ? .changesRequested : latest.contains("APPROVED") ? .approved : .none
        }
    }
}
