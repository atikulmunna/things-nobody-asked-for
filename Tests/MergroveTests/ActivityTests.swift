import Foundation
import Testing
@testable import Mergrove

/// What Home says about the things you did.
struct ActivityTests {
    static func event(_ type: String, _ repo: String, _ time: String, _ payload: String) -> String {
        #"{"type":"\#(type)","repo":{"id":1,"name":"\#(repo)"},"created_at":"2026-12-\#(time):00Z","payload":\#(payload)}"#
    }
    static func deeds(_ events: String..., titles: [String: String] = [:]) throws -> [Deed] {
        API.deeds(try GitHubClient.decode(Data("[\(events.joined(separator: ","))]".utf8)), titles: titles)
    }
    static func push(_ repo: String, _ time: String, _ branch: String, _ head: String) -> String { event("PushEvent", repo, time, #"{"ref":"refs/heads/\#(branch)","head":"\#(head)"}"#) }

    @Test func aDayOfPushesIsOneRow() throws {
        // GitHub doesn't send them in order.
        let deeds = try Self.deeds(Self.push("me/app", "20T10:00", "main", "a"), Self.push("me/app", "20T12:00", "dev", "c"), Self.push("me/app", "20T11:00", "main", "b"),
                                   Self.push("me/site", "20T11:30", "main", "d"), Self.push("me/app", "14T11:00", "main", "e"))
        #expect(deeds.map(\.text) == ["Pushed to dev and main", "Pushed to main", "Pushed to main"])
        #expect(deeds.map(\.route) == [.commit("me/app", "c"), .commit("me/site", "d"), .commit("me/app", "e")])
        #expect(Set(deeds.map(\.id)).count == 3)
    }
    @Test func aPullRequestIsOneRowWithItsTitle() throws {
        let deeds = try Self.deeds(Self.event("PullRequestEvent", "me/app", "20T10:00", #"{"action":"opened","number":7,"pull_request":{"number":7}}"#),
                                   Self.event("PullRequestEvent", "me/app", "20T12:00", #"{"action":"merged","number":7,"pull_request":{"number":7}}"#),
                                   Self.event("PullRequestEvent", "you/lib", "20T09:00", #"{"action":"opened","number":3,"pull_request":{"number":3}}"#),
                                   Self.event("IssueCommentEvent", "you/lib", "20T08:00", #"{"action":"created","issue":{"number":2,"title":"It rains","pull_request":{"url":"x"}},"comment":{"id":1}}"#),
                                   Self.event("IssuesEvent", "you/lib", "20T07:00", #"{"action":"closed","issue":{"number":1,"title":"Too slow"}}"#), titles: ["me/app#7": "Round once"])
        // Without a title there is still the number.
        #expect(deeds.map(\.text) == ["Merged Round once", "Opened #3", "Commented on It rains", "Closed Too slow"])
        #expect(deeds.map(\.kind) == [.merge, .pull, .comment, .issue] && deeds[0].route == .thread("me/app", 7))
    }
    @Test func releasesAndNewRepositories() throws {
        let deeds = try Self.deeds(Self.event("ReleaseEvent", "me/app", "20T10:00", #"{"action":"published","release":{"id":1,"name":"App 1.0","tag_name":"v1"}}"#),
                                   Self.event("ReleaseEvent", "me/app", "20T11:00", #"{"action":"published","release":{"id":2,"name":"App 1.0","tag_name":"v1"}}"#),
                                   Self.event("ReleaseEvent", "me/app", "20T09:00", #"{"action":"published","release":{"id":3,"name":"","tag_name":"v0.9"}}"#),
                                   Self.event("CreateEvent", "me/app", "20T08:00", #"{"ref":"docs","ref_type":"branch"}"#), Self.event("CreateEvent", "me/app", "20T07:30", #"{"ref":"v0.9","ref_type":"tag"}"#),
                                   Self.event("CreateEvent", "me/app", "20T07:00", #"{"ref":null,"ref_type":"repository"}"#), Self.event("WatchEvent", "you/lib", "20T06:00", #"{"action":"started"}"#))
        #expect(deeds.map(\.text) == ["Published App 1.0", "Published v0.9", "Pushed to docs", "Created app"])
        #expect(deeds.map(\.route) == [.release("me/app", 2), .release("me/app", 3), .repo("me/app", .code, ref: "docs"), .repo("me/app")])
    }
    @Test func namesInASentence() {
        #expect([["a"], ["a", "b"], ["a", "b", "c"], ["a", "b", "c", "d"]].map(Format.names) == ["a", "a and b", "a, b and c", "a, b and 2 more"])
    }

    @Test func aYearInNumbers() throws {
        let days = (1...31).map { #"{"date":"2026-10-\#($0 < 10 ? "0" : "")\#($0)","weekday":\#(($0 + 3) % 7),"contributionCount":\#($0 == 5 || $0 == 20 ? 9 : $0 < 4 ? 1 : 0),"contributionLevel":"\#($0 == 5 || $0 == 20 ? "FOURTH_QUARTILE" : $0 < 4 ? "FIRST_QUARTILE" : "NONE")"}"# }
        let json = #"{"viewer":{"contributionsCollection":{"contributionCalendar":{"weeks":[{"contributionDays":[\#(days.joined(separator: ","))]}]},"commitContributionsByRepository":[{"repository":{"nameWithOwner":"me/app","isPrivate":true},"contributions":{"totalCount":12}}]}}}"#
        let year = (try GitHubClient.decode(Data(json.utf8)) as API.YearAnswer).model
        #expect(year.total == 21 && year.activeDays == 5 && year.lastWeeks == 18 && year.weeksBefore == 3 && year.weekdays.reduce(0, +) == 21)
        // The later one of two equally busy days, on the right date in every time zone.
        #expect(year.busiest.map { Calendar.current.dateComponents([.month, .day], from: $0.date) } == DateComponents(month: 10, day: 20) && year.busiest?.level == 4)
        #expect(year.places == [Year.Place(repo: "me/app", isPrivate: true, commits: 12)])
        #expect(Year(weeks: [], places: []).busiest == nil)
    }
}

/// Asked for by Home, and quiet when there is no answer.
extension OneAtATime { @MainActor @Suite(.serialized) struct ActivityPageTests {
    let store: Store
    init() {
        FakeGitHub.sent = []; FakeGitHub.answer = (200, "{}"); FakeGitHub.route = nil; FakeGitHub.headers = [:]
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeGitHub.self]
        store = Store(environment: ["MERGROVE_PINS": "a/b"], client: GitHubClient(token: "test", config: config))
    }
    @Test func titlesComeFromTheirOwnQuestion() async throws {
        FakeGitHub.route = { line, _, _ in
            line.contains("/users/me/events") ? (200, "[\(ActivityTests.event("PullRequestEvent", "a/b", "20T10:00", #"{"action":"opened","pull_request":{"number":7}}"#))]")
                : (200, #"{"data":{"viewer":{"pullRequests":{"nodes":[{"number":7,"title":"Round once","repository":{"nameWithOwner":"a/b"}}]}}}}"#)
        }
        #expect(try await store.github().activity(of: "me").map(\.text) == ["Opened Round once"] && FakeGitHub.sent.count == 2)
    }
    @Test func aYearWithoutPrivateWorkSaysSo() async throws {
        let year = #"{"data":{"viewer":{"contributionsCollection":{"contributionCalendar":{"weeks":[]},"commitContributionsByRepository":[]}}}}"#
        FakeGitHub.route = { _, _, _ in (200, year) }; defer { FakeGitHub.headers = [:] }
        for (scopes, missing) in [("gist, read:org, repo", true), ("read:org, read:user, repo", false), ("repo, user", false), (nil, false)] as [(String?, Bool)] {
            FakeGitHub.headers = scopes.map { ["X-OAuth-Scopes": $0] } ?? [:]
            let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [FakeGitHub.self]
            #expect(try await GitHubClient(token: "test", config: config).year().isPublicOnly == missing, "\(scopes ?? "nothing said")")
        }
        #expect(GitHubSignIn.access.split(separator: " ").contains("read:user"))
        #expect(Palette.languages.count == 5 && Set(Palette.languages + Palette.ranks).count == 10)
    }
    @Test func theYearFillsEveryWindow() {
        // From the narrowest window to the widest the page gets.
        for room in 788...1_168 {
            for weeks in [53, 54] {
                let layout = YearLayout(room: Double(room), weeks: weeks), graph = Double(weeks) * layout.step - YearLayout.gap
                if layout.isRow {
                    let left = Double(room) - graph - 14 - 33 - layout.bar - 32 - YearLayout.places
                    #expect(left >= 0 && left < 90 && (12...14).contains(layout.step), "\(room) points, \(weeks) weeks")
                } else { #expect(abs(graph - Double(room)) < 0.01, "\(room) points, \(weeks) weeks") }
            }
        }
        #expect(YearLayout(room: 1_108, weeks: 53) == YearLayout(room: 1_168, weeks: 53) && YearLayout(room: 1_046, weeks: 53).isRow && !YearLayout(room: 788, weeks: 53).isRow)
    }
    @Test func streaksAndLanguages() {
        func year(_ counts: [Int], _ places: [(Int, String?)] = [], before: Int? = nil) -> Year {
            Year(weeks: [counts.enumerated().map { Year.Day(date: Date(timeIntervalSince1970: Double($0) * 86_400), weekday: $0 % 7, count: $1, level: 0) }],
                 places: places.map { Year.Place(repo: "a/b", isPrivate: false, commits: $0.0, language: $0.1) }, before: before)
        }
        // The later one of two equally long ones, and today may still be empty.
        let two = year([1, 1, 0, 2, 3, 0]); #expect(two.longest == Year.Streak(days: 2, end: Date(timeIntervalSince1970: 4 * 86_400)) && two.current == 2)
        #expect(YearView(year: two).streak() == "days in a row, and counting")
        let past = year([1, 1, 1, 0, 1]); #expect(past.longest.days == 3 && past.current == 1 && YearView(year: past).streak().hasSuffix(", 1 now"))
        #expect(year([1, 1, 0, 0]).current == 0 && !YearView(year: year([1, 1, 0, 0])).streak().contains("now") && year([0, 0]).longest == Year.Streak() && year([]).current == 0)
        let many = year([1], [(50, "Go"), (20, "Swift"), (10, "Go"), (8, nil), (5, "C"), (3, "R"), (2, "Zig"), (2, "Ada")])
        #expect(many.languages.map(\.name) == ["Go", "Swift", "C", "R", "Ada", nil] && many.languages.map(\.commits) == [60, 20, 5, 3, 2, 10] && many.places.count == 5)
        #expect(abs(many.languages.reduce(0) { $0 + $1.share } - 1) < 0.0001 && year([1], [(4, nil)]).languages.isEmpty && year([1]).languages.isEmpty)
    }
    @Test func theBusiestHoursMayPassMidnight() {
        var hours = Array(repeating: 1, count: 24); for hour in [22, 23, 0, 1, 2] { hours[hour] = 21 }
        let peak = YearView.peak(hours); #expect(peak.first == 22 && abs(peak.share - 105.0 / 124) < 0.0001)
        #expect(YearView.peak(Array(repeating: 0, count: 24)).share == 0)
    }
    /// GitHub's answer with the times of some commits.
    nonisolated private static func page(_ times: [String], next: String? = nil) -> String {
        let nodes = times.map { #"{"authoredDate":"\#($0)"}"# }.joined(separator: ","), cursor = next.map { "\"\($0)\"" } ?? "null"
        return #"{"data":{"repository":{"defaultBranchRef":{"target":{"history":{"pageInfo":{"hasNextPage":\#(next != nil),"endCursor":\#(cursor)},"nodes":[\#(nodes)]}}}}}}"#
    }
    @Test func hoursAreCountedOnceADay() async throws {
        // Its own place in the Keychain too: signing out empties it.
        let name = "dev.local.Mergrove.tests.hours", defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name); defer { defaults.removePersistentDomain(forName: name) }
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [FakeGitHub.self]
        let store = Store(environment: ["MERGROVE_PINS": "a/b"], client: GitHubClient(token: "test", config: config), defaults: defaults, keychain: Keychain(service: name))
        FakeGitHub.route = { _, body, _ in
            if body.contains("maxRepositories") { return (200, #"{"data":{"viewer":{"id":"U1","contributionsCollection":{"commitContributionsByRepository":[{"repository":{"nameWithOwner":"a/b"}},{"repository":{"nameWithOwner":"c/empty"}}]}}}}"#) }
            if body.contains("empty") { return (200, #"{"data":{"repository":{"defaultBranchRef":null}}}"#) }
            return (200, body.contains("NEXT") ? Self.page(["2026-12-20T23:10:00Z"]) : Self.page(["2026-12-20T09:59:00Z", "2026-12-21T11:30:00+02:00"], next: "NEXT"))
        }
        var clock = Calendar(identifier: .gregorian); clock.timeZone = .gmt
        // The same moment counts at the same hour, whatever clock the commit was made on.
        let hours = try await store.github().hours(calendar: clock)
        #expect(hours[9] == 2 && hours[23] == 1 && hours.reduce(0, +) == 3 && FakeGitHub.sent.count == 4)
        let first = try await store.hours(), asked = FakeGitHub.sent.count
        #expect(try await store.hours() == first && FakeGitHub.sent.count == asked && first.reduce(0, +) == 3)
        defaults.set(Date.now - 90_000, forKey: "hoursCounted")
        _ = try await store.hours(); #expect(FakeGitHub.sent.count == asked + 4)
        store.signOut(); #expect(defaults.object(forKey: "hours") == nil)
    }
    @Test func theSampleHasAYearAndActivity() throws {
        let sample = Store(environment: ["MERGROVE_DEMO": "1"])
        let year = try #require(sample.samplePage("year") as? Year), deeds = try #require(sample.samplePage("activity") as? [Deed])
        #expect((53...54).contains(year.weeks.count) && year.weeks.dropFirst().dropLast().allSatisfy { $0.map(\.weekday) == Array(0..<7) } && year.total > 500 && Set(year.weeks.joined().map(\.level)).count == 5)
        // Under the pointer: the third week's Tuesday, the names of the months, and past the end.
        let view = YearView(year: year)
        #expect(view.day(at: CGPoint(x: 30, y: 50)) == year.weeks[2][2] && view.day(at: CGPoint(x: 30, y: 12)) == nil && view.day(at: CGPoint(x: 2000, y: 50)) == nil && view.day(at: CGPoint(x: -3, y: 50)) == nil)
        #expect(year.places.allSatisfy { sample.repos[$0.repo]?.isPrivate == $0.isPrivate } && year.places.map(\.commits) == year.places.map(\.commits).sorted(by: >))
        #expect(year.languages.count == 6 && year.longest.days > 3 && year.before != nil && (sample.samplePage("hours") as? [Int])?.count == 24)
        #expect(deeds.count > 5 && deeds.map(\.date) == deeds.map(\.date).sorted(by: >) && Set(deeds.map(\.id)).count == deeds.count && deeds.allSatisfy { sample.repos[$0.repo] != nil })
    }
} }
