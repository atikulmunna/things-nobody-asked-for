import Foundation
import Testing
@testable import Mergrove

/// Your part in other people's repositories, and the kinds of your own.
struct ContributionTests {
    static func person(_ login: String?, _ weeks: [(Int, Int, Int)]) -> String {
        let list = weeks.enumerated().map { #"{"w":\#(1_790_467_200 + $0 * 604_800),"a":\#($1.1),"d":\#($1.2),"c":\#($1.0)}"# }
        return #"{"author":\#(login.map { #"{"login":"\#($0)","avatar_url":null}"# } ?? "null"),"total":\#(weeks.reduce(0) { $0 + $1.0 }),"weeks":[\#(list.joined(separator: ","))]}"#
    }
    static func people(_ all: String...) throws -> [API.Contributor] { try GitHubClient.decode(Data("[\(all.joined(separator: ","))]".utf8)) }

    @Test func yourWeeksBeginWithYourFirstCommit() throws {
        let all = try Self.people(Self.person("else", [(5, 9, 9), (1, 1, 1), (0, 0, 0), (0, 0, 0)]), Self.person("me", [(0, 0, 0), (2, 30, 4), (0, 0, 0), (1, 5, 0)]), Self.person(nil, [(1, 1, 0)]))
        let work = try #require(API.work(all, of: "me"))
        #expect(work.weeks.map(\.commits) == [2, 0, 1] && work.commits == 3 && work.added == 35 && work.removed == 4 && work.everyone == 10 && work.share == "30%")
        #expect(work.weeks[0].start == Date(timeIntervalSince1970: 1_790_467_200 + 604_800 + 43_200))
        #expect(API.work(all, of: "nobody") == Contribution.Work(weeks: [], everyone: 10))
        // In a full list you may just be further down.
        #expect(API.work(Array(repeating: all[0], count: 100), of: "me") == nil)
        #expect(Contribution.Work(weeks: [.init(start: .now, commits: 1)], everyone: 900).share == "under 1%")
    }
    @Test func aLongTimeFitsToo() throws {
        func work(_ count: Int) -> Contribution.Work { .init(weeks: (0..<count).map { .init(start: Date(timeIntervalSince1970: Double($0) * 604_800), commits: 1, added: 10, removed: 2) }, everyone: count) }
        for count in [1, 26, 27, 52, 53, 105, 300] {
            let columns = work(count).columns()
            #expect((26...52).contains(columns.count) && columns.reduce(0) { $0 + $1.commits } == count && columns.reduce(0) { $0 + $1.added } == count * 10, "\(count) weeks")
            #expect(columns.map(\.start) == columns.map(\.start).sorted() && columns.last?.commits == (count + 51) / 52 && columns.last?.span == columns.last?.commits)
        }
        #expect(work(0).columns().isEmpty && work(53).columns(26).count == 18 + 8 && work(53).columns(26).reduce(0) { $0 + $1.commits } == 53)
        let long = try #require(work(300).columns().last), one = work(1).columns(), latest = try #require(one.last)
        #expect(ContributionView.line(long).hasPrefix("6 weeks from ") && ContributionView.line(latest).hasSuffix(": 1 commit, +10 −2"))
        #expect(ContributionView.line(one[0]).hasSuffix(": nothing") && ContributionView.line(latest, short: true).hasSuffix("1970: +10 −2"))
        let columns = work(30).columns()
        #expect(ContributionView.week(at: 0, in: columns) == columns[0] && ContributionView.week(at: 12, in: columns) == columns[2] && ContributionView.week(at: 900, in: columns) == nil)
    }
    @Test func rowsShowTheSameYear() throws {
        let now = Date(timeIntervalSince1970: 1_790_467_200)
        func work(_ count: Int, endingBefore ago: Int) -> [Contribution.Week] {
            Contribution.Work(weeks: (0..<count).map { .init(start: now - Double(ago + count - 1 - $0) * 604_800, commits: 1, added: 10, removed: 2) }, everyone: count).lastYear(now)
        }
        for (count, ago, commits) in [(1, 0, 1), (9, 0, 9), (52, 0, 52), (200, 0, 52), (20, 40, 12), (5, 90, 0)] {
            let columns = work(count, endingBefore: ago)
            #expect(columns.count == 26 && columns.reduce(0) { $0 + $1.commits } == commits, "\(count) weeks, \(ago) weeks ago")
            #expect(columns.first?.start == now - 51 * 604_800 && columns.last?.start == now - 604_800)
        }
        #expect(Contribution.Work(weeks: [], everyone: 4).lastYear(now).isEmpty)
    }
}

extension OneAtATime { @MainActor @Suite(.serialized) struct ContributionPageTests {
    let store: Store
    init() {
        FakeGitHub.sent = []; FakeGitHub.answer = (200, "{}"); FakeGitHub.route = nil; FakeGitHub.headers = [:]
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeGitHub.self]
        store = Store(environment: ["MERGROVE_PINS": "a/b"], client: GitHubClient(token: "test", config: config))
    }
    nonisolated static let counts = #"{"data":{"viewer":{"login":"me"},"pulls":{"issueCount":4},"merged":{"issueCount":3}}}"#

    @Test func gitHubMayStillBeCounting() async throws {
        FakeGitHub.route = { line, _, _ in line.contains("stats/contributors") ? (202, "{}") : (200, Self.counts) }
        #expect(try await store.github().contribution("a/b") == Contribution(pulls: 4, merged: 3, work: nil, waits: 1))
        let later = try await store.github().contribution("a/b", after: Contribution(waits: 3))
        #expect(later.pause == 16 && Contribution(waits: 90).pause == 60 && Contribution().pause == nil)
        FakeGitHub.route = { line, _, _ in line.contains("stats/contributors") ? (200, "[\(ContributionTests.person("me", [(2, 30, 4)]))]") : (200, Self.counts) }
        let part = try await store.github().contribution("a/b")
        #expect(part.pause == nil && part.work?.commits == 2 && part.work?.share == "100%" && part.merged == 3)
        // A repository without a single commit.
        FakeGitHub.route = { line, _, _ in line.contains("stats/contributors") ? (204, "") : (200, Self.counts) }
        #expect(try await store.github().contribution("a/b").work?.commits == 0)
    }
    @Test func theListDoesNotAskEveryTime() async throws {
        FakeGitHub.route = { line, _, _ in line.contains("stats/contributors") ? (202, "{}") : (200, Self.counts) }
        func asked() -> Int { FakeGitHub.sent.count { "\($0)".contains("stats/contributors") } }
        // Still counting, so it does ask again.
        store.kept["part/a/b"] = try await store.part("a/b"); #expect(asked() == 1)
        FakeGitHub.route = { line, _, _ in line.contains("stats/contributors") ? (200, "[\(ContributionTests.person("me", [(2, 30, 4)]))]") : (200, Self.counts) }
        store.kept["part/a/b"] = try await store.part("a/b"); #expect(asked() == 2)
        #expect(try await store.part("a/b").work?.commits == 2); #expect(asked() == 2)
        store.refresh()
        _ = try await store.part("a/b"); #expect(asked() == 3)
    }
    @Test func theOwnerTellsTwinsApart() {
        let sample = Store(environment: ["MERGROVE_DEMO": "1"])
        #expect(sample.needsOwner("northwind/tidepool") && !sample.needsOwner("robin-halvard/tidepool") && !sample.needsOwner("northwind/ledger"))
        #expect(GitHubError.server(404).isRefusal && !GitHubError.server(502).isRefusal && !GitHubError.signedOut.isRefusal && !GitHubError.offline.isRefusal)
    }
    @Test func kindsOfRepositories() {
        let sample = Store(environment: ["MERGROVE_DEMO": "1"])
        func found(_ filter: RepoFilter) -> [String] { sample.list.filter(filter.fits).map(\.name) }
        #expect(found(.all).count == sample.order.count && found(.hidden) == ["inkwell", "boat-budget"] && found(.forked) == ["tide-tables", "stargazer"])
        sample.search = "tide"; #expect(found(.all) == ["tidepool", "tide-tables"] && found(.hidden).isEmpty && found(.forked) == ["tide-tables"])
    }
    @Test func theSampleAgreesWithTheYear() throws {
        let sample = Store(environment: ["MERGROVE_DEMO": "1"]), year = try #require(sample.samplePage("year") as? Year)
        for id in sample.sharedOrder {
            let part = try #require(sample.samplePage("part/\(id)") as? Contribution), work = try #require(part.work)
            #expect(work.commits > 0 && work.commits < work.everyone && part.merged <= part.pulls && work.weeks.first?.commits != 0, "\(id)")
            if let place = year.places.first(where: { $0.repo == id }) { #expect(place.commits == work.commits) }
        }
    }
} }
