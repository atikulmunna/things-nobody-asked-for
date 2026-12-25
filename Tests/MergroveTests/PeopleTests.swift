import Foundation
import Testing
@testable import Mergrove

/// Releases, people and languages of a repository.
extension OneAtATime { @MainActor @Suite(.serialized) struct PeopleTests {
    let store: Store
    init() {
        FakeGitHub.sent = []; FakeGitHub.answer = (200, "[]"); FakeGitHub.route = nil; FakeGitHub.headers = [:]
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeGitHub.self]
        store = Store(environment: ["MERGROVE_PINS": "a/b"], client: GitHubClient(token: "test", config: config))
    }
    private func release(_ id: Int, _ name: String, latest: Bool = false, early: Bool = false, draft: Bool = false) -> String {
        #"{"databaseId":\#(id),"name":"\#(name)","tagName":"v\#(id)","isLatest":\#(latest),"isPrerelease":\#(early),"isDraft":\#(draft),"publishedAt":\#(draft ? "null" : #""2026-12-20T10:00:00Z""#),"createdAt":"2026-12-19T10:00:00Z","author":{"login":"ann"},"releaseAssets":{"totalCount":2}}"#
    }
    private func people(_ names: [String], _ more: String = #""contributions":3"#) -> String {
        "[" + names.map { #"{"login":"\#($0)","avatar_url":"https://avatars.githubusercontent.com/u/1?v=4",\#(more)}"# }.joined(separator: ",") + "]"
    }

    @Test func releasesSayWhatTheyAre() async throws {
        let first = [release(4, "", draft: true), release(3, "Three", early: true), release(2, "Two", latest: true)].joined(separator: ","), last = release(1, "One")
        FakeGitHub.route = { _, body, _ in
            let isNext = body.contains(#""c":"next""#)
            return (200, #"{"data":{"repository":{"releases":{"totalCount":4,"nodes":[\#(isNext ? last : first)],"pageInfo":{"hasNextPage":\#(!isNext),"endCursor":"next"}}}}}"#)
        }
        let some = try await store.github().releases("a/b"), all = try await store.github().releases("a/b", count: 4)
        #expect(some.count == 3 && some.hasMore && some.total == 4 && all.count == 4 && !all.hasMore)
        #expect(all.items.map(\.kind) == [.draft, .early, .latest, .usual] && all.items.map(\.name) == ["v4", "Three", "Two", "One"])
        // A draft hasn't been published, so its date is when it was made.
        #expect(all.items[0].date == (try Date("2026-12-19T10:00:00Z", strategy: .iso8601)) && all.items[1].files == 2 && all.items[1].author == "ann")
    }
    @Test func aReleaseHasFilesToSave() async throws {
        FakeGitHub.answer = (200, #"{"name":"Two","tag_name":"v2","body":"Notes","published_at":"2026-12-20T10:00:00Z","assets":[{"id":5,"name":"App.dmg","size":2048,"download_count":7}]}"#)
        let file = try #require(try await store.github().release("a/b", 2).files.first)
        #expect(file == Artifact(id: 5, name: "App.dmg", size: 2048, expired: false, downloads: 7))
        // A run's file can have the same number and is another file.
        #expect(file.key != Artifact(id: 5, name: "App.dmg", size: 2048, expired: false).key)
        let place = FileManager.default.temporaryDirectory.appending(path: "mergrove-\(UUID().uuidString).dmg"); defer { try? FileManager.default.removeItem(at: place) }
        FakeGitHub.sent = []; FakeGitHub.place = "https://release-assets.githubusercontent.com/x?sig=1"
        FakeGitHub.route = { line, _, _ in line.contains("api.github.com") ? (302, "") : (200, "the app") }
        var asked: [String] = []
        store.downloads.choosePlace = { asked.append($0); return place }
        store.download(file, from: "a/b")
        for _ in 0..<100 { if case .saved = store.downloads.states[file.key] { break }; try await Task.sleep(for: .seconds(0.05)) }
        #expect(store.downloads.states == [file.key: .saved(place)] && asked == ["App.dmg"])
        #expect(try String(contentsOf: place, encoding: .utf8) == "the app")
        // Only with this wish GitHub sends the file and not what it knows about it. The login stays with GitHub.
        let toGitHub = FakeGitHub.sent.filter { $0.line == "GET https://api.github.com/repos/a/b/releases/assets/5" }
        #expect(toGitHub.count == 2 && toGitHub.allSatisfy { $0.accept == "application/octet-stream" && $0.login != nil })
        #expect(FakeGitHub.sent.count == 3 && FakeGitHub.sent.last?.login == nil)
    }

    @Test func contributorsComeInPages() async throws {
        let first = people((1...100).map { "p\($0)" }), last = people(["dependabot[bot]"])
        FakeGitHub.route = { line, _, _ in line.contains("a/empty") ? (204, "") : (200, line.hasSuffix("&page=1") ? first : last) }
        let some = try await store.github().contributors("a/b"), all = try await store.github().contributors("a/b", count: 101)
        #expect(some.count == 100 && some.hasMore && all.count == 101 && !all.hasMore)
        #expect(some.items[0].commits == 3 && some.items[0].person.avatar?.absoluteString == "https://avatars.githubusercontent.com/u/1?v=4&s=64")
        #expect(some.items[0].person.page?.absoluteString == "https://github.com/p1" && all.items[100].person.page?.absoluteString == "https://github.com/apps/dependabot")
        #expect(try await store.github().contributors("a/empty").items.isEmpty)
    }
    @Test func accessIsAskedForOnlyAsFarAsYouMaySee() async throws {
        let everyone = #"[{"login":"zoe","role_name":"write"},{"login":"bob","role_name":"admin"},{"login":"acme","role_name":"admin"},{"login":"amy","role_name":"write"}]"#
        FakeGitHub.route = { line, _, _ in
            line.contains("/invitations") ? (200, #"[{"id":9,"invitee":{"login":"kim"},"permissions":"write","created_at":"2026-12-20T10:00:00Z","expired":false}]"#)
                : (200, line.contains("affiliation=direct") ? #"[{"login":"zoe","role_name":"write"}]"# : everyone)
        }
        let seen = try await store.github().access("acme/app", manages: false)
        #expect(seen.members.map(\.id) == ["acme", "bob", "amy", "zoe"] && seen.members.map(\.role) == ["Owner", "Admin", "Write", "Write"] && seen.invitations.isEmpty)
        #expect(FakeGitHub.sent.count == 1 && !seen.members.contains(where: \.isDirect))
        let managed = try await store.github().access("acme/app", manages: true)
        #expect(managed.members.filter(\.isDirect).map(\.id) == ["zoe"] && managed.invitations.map(\.person?.login) == ["kim"] && managed.invitations[0].role == "Write")
    }
    @Test func changesToAccess() async throws {
        #expect(await store.apply(.invite("a/b", "kim-lee", role: "push")) == nil)
        #expect(await store.apply(.cancelInvitation("a/b", 9)) == nil)
        #expect(await store.apply(.removeCollaborator("a/b", "kim-lee")) == nil)
        #expect(FakeGitHub.sent.map(\.line) == ["PUT https://api.github.com/repos/a/b/collaborators/kim-lee", "DELETE https://api.github.com/repos/a/b/invitations/9", "DELETE https://api.github.com/repos/a/b/collaborators/kim-lee"])
        #expect(FakeGitHub.sent[0].body == #"{"permission":"push"}"# && FakeGitHub.sent[1].body.isEmpty && store.edits == 3)
    }
    @Test func onlyNamesBecomeAddresses() {
        #expect(Access.login(" @kim-lee ") == "kim-lee" && Access.login("kim_acme") == "kim_acme")
        for typed in ["", "@", "kim lee", "kim/../x", "kim?x=1", "-kim", "kim@example.com", String(repeating: "k", count: 40)] { #expect(Access.login(typed) == nil, "\(typed)") }
        #expect(Access.spoken("push") == "Write" && Access.spoken("pull") == "Read" && Access.spoken("maintain") == "Maintain")
    }

    @Test func theColumnAsksOnce() async throws {
        let facts = #"{"data":{"repository":{"languages":{"totalSize":1000,"edges":[{"size":700,"node":{"name":"Zig"}},{"size":300,"node":{"name":"C"}}]},"releases":{"totalCount":2,"nodes":[\#(release(3, "Three", early: true))]},"latestRelease":\#(release(2, "Two", latest: true))}}}"#
        let some = people(["ann", "bob"], #""contributions":3,"role_name":"write""#)
        var refuses = false
        FakeGitHub.route = { line, _, _ in line.contains("graphql") ? (200, facts) : refuses ? (403, "{}") : (200, some) }
        let about = try await store.about("a/b")
        #expect(about.latest?.id == 2 && about.releases == 2 && about.languages.map(\.name) == ["Zig", "C"] && about.contributors.map(\.id) == ["ann", "bob"])
        // Nobody said that you can change it, so GitHub would refuse to tell who has access.
        #expect(about.members == nil && !FakeGitHub.sent.contains { $0.line.contains("collaborators") } && store.known("contributors/a/b") == 2)
        // It is worth showing without the people too.
        refuses = true
        #expect(try await store.about("a/b").contributors.isEmpty)
    }
    @Test func fiveLanguagesAndTheRest() {
        let parts = LanguageBar.parts([("A", 500), ("B", 200), ("C", 100), ("D", 80), ("E", 60), ("F", 40), ("G", 0)], of: 1000)
        #expect(parts.map(\.name) == ["A", "B", "C", "D", "E", nil] && abs(parts.reduce(0) { $0 + $1.share } - 1) < 0.0001)
        #expect(LanguageBar.parts([("A", 5)], of: 5).count == 1 && LanguageBar.parts([], of: 0).isEmpty)
    }
    @Test func linksToReleasesAndPeople() throws {
        func route(_ link: String) -> Route? { Route(link: URL(string: link)!) }
        #expect(route("https://github.com/a/b/releases") == .repo("a/b", .releases) && route("https://github.com/a/b/graphs/contributors") == .repo("a/b", .people))
        #expect(Route.repo("a/b", .releases).web.absoluteString == "https://github.com/a/b/releases" && Route.repo("a/b", .people).web.absoluteString == "https://github.com/a/b/graphs/contributors")
        // Only the tag is known here, so the browser is the better place.
        #expect(route("https://github.com/a/b/releases/tag/v1") == nil && route("https://github.com/a/b/graphs/traffic") == nil)
    }
    @Test func theSampleHasThemToo() throws {
        let sample = Store(environment: ["MERGROVE_DEMO": "1"])
        for repo in sample.repos.values {
            let about = try #require(sample.samplePage("about/\(repo.id)") as? About), releases = try #require(sample.samplePage("releases/\(repo.id)") as? Listing<ReleaseSummary>)
            let people = try #require(sample.samplePage("contributors/\(repo.id)") as? Listing<Contributor>), access = try #require(sample.samplePage("access/\(repo.id)") as? Access)
            #expect(about.releases == releases.count && about.contributors == people.items && about.members == access.members, "\(repo.id)")
            #expect(Set(people.items.map(\.id)).count == people.count && Set(access.members.map(\.id)).count == access.members.count && access.members.contains { $0.id == DemoFeed.you }, "\(repo.id)")
            #expect(repo.canManage == (repo.owner == DemoFeed.you) && about.languages.first?.name == (repo.language == "Markdown" ? nil : repo.language), "\(repo.id)")
            // Your commits are the same number here and in your part.
            #expect(people.items.first { $0.id == DemoFeed.you }?.commits == (sample.samplePage("part/\(repo.id)") as? Contribution)?.work?.commits, "\(repo.id)")
            for release in releases.items { #expect((sample.samplePage("release/\(repo.id)/\(release.id)") as? API.Release)?.files.count == release.files, "\(repo.id) \(release.name)") }
        }
    }
} }
