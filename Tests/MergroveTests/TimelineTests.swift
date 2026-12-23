import Foundation
import Testing
@testable import Mergrove

struct TimelineTests {
    func events(_ json: String, commits: [Commit] = []) throws -> [Event] {
        let list: [API.Happening] = try GitHubClient.decode(Data("[\(json)]".utf8))
        return API.events(list, commits: commits, repo: "a/b", created: Date(timeIntervalSince1970: 0))
    }
    func commit(_ id: String, by login: String = "ann", at time: Double = 0) -> Commit {
        Commit(id: id, headline: "Do \(id)", author: Person(login: login, avatar: nil), name: login, date: Date(timeIntervalSince1970: time))
    }
    func says(_ event: Event) -> String {
        event.words.map { switch $0 { case .plain(let s), .strong(let s), .code(let s): s } }.joined()
    }
    func at(_ kind: String, _ time: String, _ rest: String = "", by: String = "ann") -> String {
        #"{"__typename":"\#(kind)","id":"\#(kind)\#(time)","createdAt":"2026-12-24T\#(time)Z","actor":{"login":"\#(by)","avatarUrl":null}\#(rest.isEmpty ? "" : ",\(rest)")}"#
    }

    @Test func commitsInARowAreOnePush() throws {
        let push = { (id: String) in #"{"__typename":"PullRequestCommit","id":"\#(id)","commit":{"oid":"\#(id)"}}"# }
        let found = try events([push("c1"), push("c2"), at("IssueComment", "10:00:00"), push("c3")].joined(separator: ","), commits: [commit("c1"), commit("c2"), commit("c3")])
        #expect(found.map(says) == ["added 2 commits", "added a commit"] && found[0].commits.map(\.id) == ["c1", "c2"])
        // An old commit pushed after a comment stays after it.
        #expect(found[1].date > found[0].date)
    }
    @Test func labelsAddedTogetherAreOneLine() throws {
        let label = { (name: String) in #""label":{"name":"\#(name)","color":"1D9E75"}"# }
        let found = try events([at("LabeledEvent", "10:00:00", label("one")), at("LabeledEvent", "10:00:02", label("two")), at("LabeledEvent", "10:30:00", label("three"))].joined(separator: ","))
        #expect(found.map { $0.tags.map(\.name) } == [["one", "two"], ["three"]] && found.map(says) == ["added the labels", "added the label"] && found[0].tags[0].hex == 0x1D9E75)
    }
    @Test func reviewersAskedTogetherAreOneLine() throws {
        let found = try events([at("ReviewRequestedEvent", "10:00:00", #""requestedReviewer":{"login":"bo"}"#), at("ReviewRequestedEvent", "10:00:01", #""requestedReviewer":{"name":"core"}"#)].joined(separator: ","))
        #expect(found.map(says) == ["asked bo and core for a review"])
    }
    @Test func mergingIsNotAlsoClosing() throws {
        let found = try events([at("MergedEvent", "10:00:00", #""mergeRefName":"main","commit":{"oid":"abcdef123"}"#), at("ReferencedEvent", "10:00:00", #""commit":{"oid":"abcdef123","messageHeadline":"X"}"#), at("ClosedEvent", "10:00:00"), at("HeadRefDeletedEvent", "10:00:05")].joined(separator: ","))
        #expect(found.map(says) == ["merged this into main", "mentioned this in abcdef1 X", "deleted the branch"] && found[0].route == .commit("a/b", "abcdef123"))
    }
    @Test func closingSaysWhyAndWithWhat() throws {
        let pull = #""stateReason":"COMPLETED","closer":{"__typename":"PullRequest","number":4,"title":"T","repository":{"nameWithOwner":"a/b"}}"#
        let found = try events([at("ClosedEvent", "10:00:00", #""stateReason":"NOT_PLANNED""#), at("ReopenedEvent", "11:00:00"), at("ClosedEvent", "12:00:00", pull)].joined(separator: ","))
        #expect(found.map(says) == ["closed this as not planned", "reopened this", "closed this with #4"] && found[2].route == .thread("a/b", 4) && found.map(\.tone) == [.bad, .good, .good])
    }
    @Test func forcePushesAreCounted() throws {
        let push = { (time: String, id: String) in at("HeadRefForcePushedEvent", time, #""beforeCommit":null,"afterCommit":{"oid":"\#(id)"}"#) }
        #expect(try events([push("10:00:00", "1111111a"), push("10:20:00", "2222222b"), at("IssueComment", "11:00:00"), push("15:00:00", "3333333c")].joined(separator: ",")).map(says)
            == ["force-pushed the branch 2 times, now at 2222222", "force-pushed the branch, now at 3333333"])
    }
    @Test func reviewsDecideWhereGitHubDoesNot() {
        #expect(ReviewState(nil, latest: []) == .none && ReviewState(nil, latest: ["COMMENTED", "APPROVED"]) == .approved && ReviewState(nil, latest: ["APPROVED", "CHANGES_REQUESTED"]) == .changesRequested)
        #expect(ReviewState("REVIEW_REQUIRED", latest: ["APPROVED"]) == .needed)
    }
    @Test func commitLinksOpenHere() throws {
        #expect(Route(link: try #require(URL(string: "https://github.com/a/b/commit/abc123"))) == .commit("a/b", "abc123"))
        #expect(Route(link: try #require(URL(string: "https://github.com/a/b/pull/4/commits/abc123"))) == .commit("a/b", "abc123"))
        #expect(Route(link: try #require(URL(string: "https://github.com/a/b/pull/4/commits"))) == .thread("a/b", 4, .commits))
        #expect(Route.commit("a/b", "abc").web.absoluteString == "https://github.com/a/b/commit/abc")
    }
    @Test func onlyIssuesAreAskedWhyTheyClosed() {
        #expect(API.timeline(pull: false).contains("stateReason") && !API.timeline(pull: true).contains("stateReason"))
        #expect(API.timeline(pull: true).contains("CLOSED_EVENT") && API.timeline(pull: false).contains("CLOSED_EVENT"))
    }
    @Test func longCommitMessagesStartFolded() {
        #expect(!CommitMessage.isLong("One\n\nTwo") && CommitMessage.isLong(Array(repeating: "x", count: 8).joined(separator: "\n")))
        #expect(CommitMessage.start(of: "a\nb\nc\n\nd\ne\nf\ng") == "a\nb\nc …" && CommitMessage.start(of: "a\n\nb\nc\nd\ne\nf\ng") == "a\n\nb\nc\nd\ne …")
    }
    @Test func theQuestionNamesEveryKindItReads() {
        let pull = API.timeline(pull: true), issue = API.timeline(pull: false)
        #expect(pull.contains("PULL_REQUEST_COMMIT,") && pull.contains("HEAD_REF_FORCE_PUSHED_EVENT") && issue.contains("CROSS_REFERENCED_EVENT") && !issue.contains("MERGED_EVENT"))
    }
}
