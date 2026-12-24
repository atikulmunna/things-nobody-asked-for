import AppKit
import Testing
@testable import Mergrove

extension OneAtATime { @MainActor @Suite(.serialized) struct DownloadTests {
    let store: Store, file = Artifact(id: 5, name: "daily-report", size: 2048, expired: false)
    let place = FileManager.default.temporaryDirectory.appending(path: "mergrove-\(UUID().uuidString).zip")
    init() {
        FakeGitHub.sent = []; FakeGitHub.answer = nil
        FakeGitHub.place = "https://productionresultssa0.blob.core.windows.net/a/b?sig=x&rscd=attachment%3B+filename%3D%22daily-report.zip%22"
        FakeGitHub.route = { line, _, _ in line.contains("api.github.com") ? (302, "") : (200, "PK the file") }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeGitHub.self]
        store = Store(environment: ["MERGROVE_PINS": "a/b"], client: GitHubClient(token: "test", config: config))
    }
    func finish() async throws {
        for _ in 0..<100 {
            switch store.downloads.states[5] { case .asking, .loading: try await Task.sleep(for: .seconds(0.05)); default: return }
        }
    }

    @Test func savesWhereYouSay() async throws {
        var asked: [String] = []
        store.downloads.choosePlace = { [place] in asked.append($0); return place }
        try Data("an older one".utf8).write(to: place)
        defer { try? FileManager.default.removeItem(at: place) }
        store.download(file, from: "a/b"); try await finish()
        #expect(store.downloads.states[5] == .saved(place) && asked == ["daily-report.zip"])
        #expect(try String(contentsOf: place, encoding: .utf8) == "PK the file")
        #expect(try place.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties?[kLSQuarantineAgentNameKey as String] as? String == "Mergrove")
        // The login goes to GitHub's own address and never to the place the file is kept.
        #expect(FakeGitHub.sent.allSatisfy { ($0.login != nil) == $0.line.hasPrefix("GET https://api.github.com/repos/a/b/actions/artifacts/5/zip") })
        #expect(FakeGitHub.sent.last?.line.contains("blob.core.windows.net") == true)
    }
    @Test func changingYourMindSavesNothing() async throws {
        store.downloads.choosePlace = { _ in nil }
        store.download(file, from: "a/b"); try await finish()
        #expect(store.downloads.states.isEmpty && FakeGitHub.sent.count == 1)
    }
    @Test func saysWhatWentWrong() async throws {
        store.downloads.choosePlace = { [place] _ in place }
        FakeGitHub.route = { _, _, _ in (410, "{}") }
        store.download(file, from: "a/b"); try await finish()
        #expect(store.downloads.states[5] == .failed("GitHub has already deleted this"))
        // Only GitHub's own storage is followed.
        FakeGitHub.route = nil; FakeGitHub.answer = (302, ""); FakeGitHub.place = "https://example.com/daily-report.zip"
        store.download(file, from: "a/b"); try await finish()
        #expect(store.downloads.states[5] == .failed("GitHub's answer couldn't be read") && !FileManager.default.fileExists(atPath: place.path))
    }
    @Test func aRunListsItsFiles() async throws {
        let times = #""created_at":"2026-12-23T20:38:30Z","updated_at":"2026-12-23T20:40:00Z""#
        func artifact(_ id: Int, _ name: String, _ day: Int, _ expired: Bool = false) -> String {
            #"{"id":\#(id),"name":"\#(name)","size_in_bytes":6660,"expired":\#(expired),"created_at":"2026-12-\#(day)T20:39:54Z"}"#
        }
        var files = #"{"artifacts":[\#(artifact(1, "report", 20)),\#(artifact(2, "report", 23)),\#(artifact(3, "build", 23, true))]}"#
        FakeGitHub.route = { line, _, _ in
            line.contains("/jobs") ? (200, #"{"jobs":[]}"#) : line.contains("/artifacts") ? (files == "" ? 500 : 200, files)
                : (200, #"{"id":9,"workflow_id":1,"run_number":4,"name":"Daily","status":"completed","conclusion":"success",\#(times)}"#)
        }
        #expect(try await store.github().run("a/b", 9).artifacts == [Artifact(id: 3, name: "build", size: 6660, expired: true), Artifact(id: 2, name: "report", size: 6660, expired: false)])
        files = ""
        #expect(try await store.github().run("a/b", 9).artifacts == [])
    }
    @Test func namesFromLinks() throws {
        func name(_ value: String) -> String? { GitHubClient.fileName(URL(string: "https://x.blob.core.windows.net/a?rscd=\(value.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)")!) }
        #expect(name("attachment; filename=\"a b.zip\"") == "a b.zip" && name("attachment; filename=\"../../x.sh\"") == "-..-x.sh" && name("attachment") == nil)
    }
} }
