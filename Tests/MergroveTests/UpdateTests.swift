import AppKit
import CryptoKit
import Testing
@testable import Mergrove

/// Answers with files from a list instead of the web.
final class FakeFiles: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var files: [String: Data] = [:]
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var logins = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        if request.value(forHTTPHeaderField: "Authorization") != nil { Self.logins += 1 }
        guard Self.status != 0 else { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        let file = Self.files[request.url!.path], status = file == nil ? 404 : Self.status
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: file ?? Data()); client?.urlProtocolDidFinishLoading(self)
    }
}

extension OneAtATime { @MainActor @Suite(.serialized) final class UpdateTests {
    let name = "mergrove-tests-updates", defaults: UserDefaults, updater: Updater, key = Curve25519.Signing.PrivateKey()
    let folder = FileManager.default.temporaryDirectory.appending(path: "mergrove-\(UUID().uuidString).noindex")
    var told: [Notice] = [], replaced: [(new: URL, folder: URL, build: Int)] = [], buildOfNew: String?

    init() throws {
        defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        FakeFiles.files = [:]; FakeFiles.status = 200; FakeFiles.logins = 0
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeFiles.self]
        updater = Updater(defaults: defaults, network: config, running: .init(version: "1.4.0", build: 7, id: "dev.local.Mergrove.tests", place: folder.appending(path: "Old"),
            feed: URL(string: "https://raw.example/mergrove.json"), files: URL(string: "https://files.example/"), key: key.publicKey.rawRepresentation.base64EncodedString()))
        updater.tell = { [unowned self] in told.append($0) }
        updater.replace = { [unowned self] new, folder, build in replaced.append((new, folder, build)); buildOfNew = NSDictionary(contentsOf: new.appending(path: "Contents/Info.plist"))?["CFBundleVersion"] as? String }
    }
    isolated deinit { try? FileManager.default.removeItem(at: folder); defaults.removePersistentDomain(forName: name) }

    func list(_ build: Int, version: String = "1.5.0", tag: String = "mergrove-v1.5.0", dmg: String = "Mergrove-1.5.0.dmg") {
        FakeFiles.files["/mergrove.json"] = Data(#"{"version":"\#(version)","build":\#(build),"tag":"\#(tag)","dmg":"\#(dmg)","notes":"New things."}"#.utf8)
    }
    /// A release like a real one, with an app in it that is only a name and a number.
    func release(id: String = "dev.local.Mergrove.tests", build: Int = 8) throws {
        list(8)
        let app = folder.appending(path: "image/Mergrove.app/Contents"), image = folder.appending(path: "Mergrove-1.5.0.dmg")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleVersion": "\(build)", "CFBundlePackageType": "APPL"], format: .xml, options: 0).write(to: app.appending(path: "Info.plist"))
        try run("/usr/bin/hdiutil", ["makehybrid", "-quiet", "-hfs", "-hfs-volume-name", "Mergrove Test", "-o", image.path, folder.appending(path: "image").path])
        try offer(Data(contentsOf: image))
        try FileManager.default.removeItem(at: folder.appending(path: "image"))
    }
    func offer(_ image: Data) throws {
        let sum = SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined(), sums = Data("\(sum)  Mergrove-1.5.0.dmg\n".utf8)
        FakeFiles.files["/mergrove-v1.5.0/Mergrove-1.5.0.dmg"] = image
        FakeFiles.files["/mergrove-v1.5.0/SHA256SUMS"] = sums
        FakeFiles.files["/mergrove-v1.5.0/SHA256SUMS.sig"] = Data(try key.signature(for: sums).base64EncodedString().utf8)
    }
    @discardableResult func run(_ tool: String, _ words: [String], _ environment: [String: String]? = nil) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: tool); process.arguments = words; process.standardError = FileHandle.nullDevice
        if let environment { process.environment = environment }
        try process.run(); process.waitUntilExit()
        return process.terminationStatus
    }
    var leftovers: Bool { FileManager.default.fileExists(atPath: FileManager.default.temporaryDirectory.appending(path: "Mergrove Update 8.noindex").path) }

    @Test func offersANewerOne() async {
        list(8)
        await updater.check(quietly: true)
        #expect(updater.found == Update(version: "1.5.0", build: 8, tag: "mergrove-v1.5.0", file: "Mergrove-1.5.0.dmg", notes: "New things.") && !updater.asks)
        #expect(told.count == 1 && told[0].offersUpdate && told[0].text.contains("1.5.0"))
        // From the menu it asks right away.
        await updater.ask(); #expect(updater.asks && told.count == 1 && updater.state == .idle)
        #expect(updater.found?.web.absoluteString == "https://github.com/atikulmunna/things-nobody-asked-for/releases/tag/mergrove-v1.5.0")
    }
    @Test(arguments: [7, 6]) func sameOrOlderIsNothingNew(build: Int) async {
        list(build)
        await updater.check(quietly: true); #expect(updater.found == nil && told.isEmpty)
        await updater.check(); #expect(told.map(\.text) == ["Mergrove 1.4.0 is the newest version"] && told[0].passed && !updater.asks)
    }
    @Test func saysWhyItCannotLook() async {
        func result() async -> String? { told = []; await updater.check(quietly: true); let quiet = told.isEmpty; await updater.check(); return quiet && told.first?.passed == false ? told.first?.text : nil }
        #expect(await result() == UpdateError.missing.message)
        FakeFiles.files["/mergrove.json"] = Data("<html>".utf8); #expect(await result() == GitHubError.unreadable.message)
        // Names that would lead somewhere else.
        list(8, tag: "mactoys-v1.0.10"); #expect(await result() == GitHubError.unreadable.message)
        list(8, dmg: "../../x.dmg"); #expect(await result() == GitHubError.unreadable.message)
        list(8); FakeFiles.status = 503; #expect(await result() == GitHubError.server(503).message)
        FakeFiles.status = 0; #expect(await result() == GitHubError.offline.message)
        #expect(updater.found == nil && updater.state == .idle && updater.isDue())
    }
    @Test func looksOnceADayUnlessTurnedOff() async {
        list(7)
        #expect(updater.isDue())
        await updater.check(quietly: true)
        #expect(!updater.isDue() && !updater.isDue(.now + 86_000) && updater.isDue(.now + 86_500))
        // A clock that was wrong once is no reason to stop for good.
        #expect(updater.isDue(.now - 100_000))
        updater.byItself = false
        #expect(!updater.isDue(.now + 900_000) && !Updater(defaults: defaults, running: updater.running).byItself)
    }
    @Test func installsWhatIsSigned() async throws {
        try release()
        await updater.check(); await updater.install()
        #expect(told.isEmpty && replaced.count == 1 && replaced.first?.build == 8 && replaced.first?.new.lastPathComponent == "Mergrove.new")
        #expect(buildOfNew == "8" && updater.state == .idle && FakeFiles.logins == 0)
        // The image is no longer open.
        #expect((try? FileManager.default.contentsOfDirectory(atPath: replaced[0].folder.appending(path: "image").path)) ?? [] == [])
        try FileManager.default.removeItem(at: replaced[0].folder)
    }
    @Test func refusesEverythingElse() async throws {
        func result() async -> String? { told = []; await updater.install(); return replaced.isEmpty && !leftovers && updater.state == .idle ? told.first?.text : nil }
        list(8); await updater.check()
        // Not signed by the right key, or changed after signing.
        let image = Data("not really an image".utf8), path = "/mergrove-v1.5.0/"
        try offer(image)
        let sums = FakeFiles.files[path + "SHA256SUMS"]!
        FakeFiles.files[path + "SHA256SUMS.sig"] = Data(try Curve25519.Signing.PrivateKey().signature(for: sums).base64EncodedString().utf8)
        #expect(await result() == UpdateError.unsigned.message)
        try offer(image); FakeFiles.files[path + "SHA256SUMS"] = sums + Data("x".utf8); #expect(await result() == UpdateError.unsigned.message)
        // Another file than the one that was signed, or none.
        try offer(image); FakeFiles.files[path + "Mergrove-1.5.0.dmg"] = Data("something else".utf8); #expect(await result() == UpdateError.damaged.message)
        FakeFiles.files[path + "Mergrove-1.5.0.dmg"] = nil; #expect(await result() == UpdateError.missing.message)
        try offer(image); #expect(await result() == UpdateError.unopened.message)
        // Signed, but another app, or an old one under a new name.
        try release(id: "dev.local.Other"); #expect(await result() == UpdateError.damaged.message)
        try FileManager.default.removeItem(at: folder.appending(path: "Mergrove-1.5.0.dmg"))
        try release(build: 6); #expect(await result() == UpdateError.damaged.message)
    }
    @Test func theOldOneStaysIfTheNewOneCannotBeCopied() throws {
        let place = folder.appending(path: "Place"), new = folder.appending(path: "work/New"), work = folder.appending(path: "work"), files = FileManager.default
        func content() -> String? { try? String(contentsOf: place.appending(path: "version"), encoding: .utf8) }
        func swap() throws -> Int32 { try run("/bin/sh", ["-c", Updater.swap], ["OLD": "999999", "PLACE": place.path, "NEW": new.path, "FOLDER": work.path, "PATH": "/usr/bin:/bin"]) }
        for directory in [place, new] { try files.createDirectory(at: directory, withIntermediateDirectories: true) }
        try Data("old".utf8).write(to: place.appending(path: "version")); try Data("new".utf8).write(to: new.appending(path: "version"))
        try Data().write(to: place.appending(path: "gone in the new one"))
        #expect(try swap() == 0 && content() == "new" && files.contentsOfDirectory(atPath: folder.path) == ["Place"] && files.contentsOfDirectory(atPath: place.path) == ["version"])
        // Now there is nothing to copy.
        #expect(try swap() == 0 && content() == "new" && files.contentsOfDirectory(atPath: folder.path) == ["Place"])
    }
    @Test func whatIsNewOpensInHere() async throws {
        FakeGitHub.sent = []; FakeGitHub.answer = nil; defer { FakeGitHub.route = nil }
        FakeGitHub.route = { line, _, _ in line.hasSuffix("/releases/tags/mergrove-v1.5.0") ? (200, #"{"id":77}"#) : (404, "{}") }
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [FakeGitHub.self]
        let store = Store(environment: ["MERGROVE_PINS": "a/b"], client: GitHubClient(token: "test", config: config))
        await store.showNews(of: Update(version: "1.5.0", build: 8, tag: "mergrove-v1.5.0", file: "", notes: ""))
        #expect(store.path == [.release("atikulmunna/things-nobody-asked-for", 77)])
        // A copy that isn't an app has nowhere to look.
        #expect(!store.updater.isAble)
    }
    @Test func saysHowItWentAfterwards() {
        updater.arrive(); #expect(told.isEmpty)
        defaults.set(7, forKey: "updating"); updater.arrive(); #expect(told.map(\.text) == ["Mergrove 1.4.0 is installed"])
        defaults.set(8, forKey: "updating"); updater.arrive(); #expect(told.count == 2 && told[1].passed == false)
        updater.arrive(); #expect(told.count == 2)
    }
} }
