import CryptoKit
import XCTest
@testable import JunkDroidCore

/// Answers with files from a list instead of the web.
private final class FakeWeb: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var files: [String: Data] = [:]
    nonisolated(unsafe) static var status = 200
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard Self.status != 0 else { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        let file = Self.files[request.url!.path], status = file == nil ? 404 : Self.status
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: file ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// Settings that are never written to disk.
private final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func set(_ value: Int, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
}

/// Updates with releases and keys made up for each test. Nothing goes online and no real app is replaced.
@MainActor
final class UpdateTests: XCTestCase {
    private let path = "/junkdroid-v1.0.1/"
    private var defaults: UserDefaults!, updater: Updater!, folder: URL!
    private var key = Curve25519.Signing.PrivateKey()
    private var replaced: [(new: URL, folder: URL, build: Int)] = []

    override func setUp() async throws {
        defaults = MemoryDefaults()
        FakeWeb.files = [:]
        FakeWeb.status = 200
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("junkdroid-update-\(UUID().uuidString).noindex")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        updater = Updater(running: .init(version: "1.0.0", build: 10, id: "junkdroid.tests", place: folder.appendingPathComponent("Old"),
                                         feed: URL(string: "https://raw.example/junkdroid.json"), files: URL(string: "https://files.example/"),
                                         key: key.publicKey.rawRepresentation.base64EncodedString()),
                          defaults: defaults, protocols: [FakeWeb.self])
        updater.replace = { [unowned self] in replaced.append(($0, $1, $2)) }
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func list(_ build: Int, tag: String = "junkdroid-v1.0.1", dmg: String = "JunkDroid-1.0.1.dmg") {
        FakeWeb.files["/junkdroid.json"] = Data(#"{"version":"1.0.1","build":\#(build),"tag":"\#(tag)","dmg":"\#(dmg)","notes":"New things."}"#.utf8)
    }

    private func offer(_ image: Data) throws {
        let sums = Data("\(SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined())  JunkDroid-1.0.1.dmg\n".utf8)
        FakeWeb.files[path + "JunkDroid-1.0.1.dmg"] = image
        FakeWeb.files[path + "SHA256SUMS"] = sums
        FakeWeb.files[path + "SHA256SUMS.sig"] = Data(try key.signature(for: sums).base64EncodedString().utf8)
    }

    /// A release like a real one, with an app in it that is only a name and a number.
    private func release(id: String = "junkdroid.tests", build: Int = 11) throws {
        list(11)
        let source = folder.appendingPathComponent("source"), image = folder.appendingPathComponent("made.dmg")
        let app = source.appendingPathComponent("JunkDroid.app/Contents")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleVersion": "\(build)"], format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Info.plist"))
        XCTAssertEqual(try run("/usr/bin/hdiutil", ["makehybrid", "-quiet", "-hfs", "-hfs-volume-name", "JunkDroid Test", "-o", image.path, source.path]), 0)
        try offer(Data(contentsOf: image))
        try FileManager.default.removeItem(at: source)
        try FileManager.default.removeItem(at: image)
    }

    private func run(_ tool: String, _ words: [String], _ environment: [String: String]? = nil) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = words
        process.standardError = FileHandle.nullDevice
        if let environment { process.environment = environment }
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private var leftovers: Bool {
        FileManager.default.fileExists(atPath: FileManager.default.temporaryDirectory.appendingPathComponent("JunkDroid Update 11.noindex").path)
    }

    func testOffersANewerOne() async {
        list(11)
        await updater.check(quietly: true)
        XCTAssertEqual(updater.found, Update(version: "1.0.1", build: 11, tag: "junkdroid-v1.0.1", file: "JunkDroid-1.0.1.dmg", notes: "New things."))
        XCTAssertEqual(updater.notice, .init(text: "JunkDroid 1.0.1 is available", offersUpdate: true))
        XCTAssertFalse(updater.asks)
        // From the menu it asks right away.
        await updater.ask()
        XCTAssertTrue(updater.asks)
        XCTAssertEqual(updater.state, .idle)
        XCTAssertEqual(updater.found?.page.absoluteString, "https://github.com/atikulmunna/things-nobody-asked-for/releases/tag/junkdroid-v1.0.1")
    }

    func testSameOrOlderIsNothingNew() async {
        for build in [10, 9] {
            list(build)
            updater.notice = nil
            await updater.check(quietly: true)
            XCTAssertNil(updater.found)
            XCTAssertNil(updater.notice)
            await updater.check()
            XCTAssertEqual(updater.notice, .init(text: "JunkDroid 1.0.0 is the newest version"))
            XCTAssertFalse(updater.asks)
        }
    }

    func testSaysWhyItCannotLook() async {
        func expect(_ error: UpdateError, line: UInt = #line) async {
            updater.notice = nil
            await updater.check(quietly: true)
            XCTAssertNil(updater.notice, line: line)
            await updater.check()
            XCTAssertEqual(updater.notice, .init(text: error.message, isProblem: true), line: line)
        }
        await expect(.missing)
        FakeWeb.files["/junkdroid.json"] = Data("<html>".utf8); await expect(.unreadable)
        // Names that would lead somewhere else.
        list(11, tag: "mergrove-v1.5.0"); await expect(.unreadable)
        list(11, tag: "junkdroid-v1/../../x"); await expect(.unreadable)
        list(11, dmg: "../../x.dmg"); await expect(.unreadable)
        list(11); FakeWeb.status = 503; await expect(.busy)
        FakeWeb.status = 0; await expect(.offline)
        XCTAssertNil(updater.found)
        XCTAssertTrue(updater.isDue())
    }

    func testLooksOnceADayUnlessTurnedOff() async {
        list(10)
        XCTAssertTrue(updater.isDue())
        await updater.check(quietly: true)
        XCTAssertFalse(updater.isDue())
        XCTAssertFalse(updater.isDue(Date() + 86_000))
        XCTAssertTrue(updater.isDue(Date() + 86_500))
        XCTAssertTrue(updater.isDue(Date() - 100_000))
        updater.checksByItself = false
        XCTAssertFalse(updater.isDue(Date() + 900_000))
        XCTAssertFalse(Updater(running: updater.running, defaults: defaults).checksByItself)
    }

    func testInstallsWhatIsSigned() async throws {
        try release()
        await updater.check()
        await updater.install()
        XCTAssertNil(updater.notice)
        XCTAssertEqual(updater.state, .idle)
        XCTAssertEqual(replaced.count, 1)
        let done = try XCTUnwrap(replaced.first)
        XCTAssertEqual(done.build, 11)
        XCTAssertEqual(NSDictionary(contentsOf: done.new.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String, "11")
        // The image is no longer open.
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: done.folder.appendingPathComponent("image").path)) ?? [], [])
        try FileManager.default.removeItem(at: done.folder)
    }

    func testRefusesEverythingElse() async throws {
        func expect(_ error: UpdateError, line: UInt = #line) async {
            await updater.install()
            XCTAssertEqual(updater.notice, .init(text: error.message, isProblem: true), line: line)
            XCTAssertTrue(replaced.isEmpty, line: line)
            XCTAssertFalse(leftovers, line: line)
            XCTAssertEqual(updater.state, .idle, line: line)
        }
        list(11)
        await updater.check()
        let image = Data("not really an image".utf8)
        // Not signed by the right key, or changed after signing.
        try offer(image)
        let sums = try XCTUnwrap(FakeWeb.files[path + "SHA256SUMS"])
        FakeWeb.files[path + "SHA256SUMS.sig"] = Data(try Curve25519.Signing.PrivateKey().signature(for: sums).base64EncodedString().utf8)
        await expect(.unsigned)
        try offer(image); FakeWeb.files[path + "SHA256SUMS"] = sums + Data("x".utf8); await expect(.unsigned)
        // Another file than the one that was signed, or none.
        try offer(image); FakeWeb.files[path + "JunkDroid-1.0.1.dmg"] = Data("something else".utf8); await expect(.damaged)
        FakeWeb.files[path + "JunkDroid-1.0.1.dmg"] = nil; await expect(.missing)
        try offer(image); await expect(.unopened)
        // Signed, but another app, or an old one under a new name.
        try release(id: "junkdroid.other"); await expect(.damaged)
        try release(build: 9); await expect(.damaged)
    }

    /// Quitting in the middle of a cleanup, or while Undo is on offer, would lose it.
    func testWaitsForACleanup() async throws {
        try release()
        await updater.check()
        var busy = 3
        updater.isBusy = { [unowned self] in
            XCTAssertTrue(replaced.isEmpty)
            busy -= 1
            return busy > 0
        }
        await updater.install()
        XCTAssertEqual(busy, 0)
        XCTAssertEqual(replaced.count, 1)
        try FileManager.default.removeItem(at: replaced[0].folder)
    }

    func testOpensTheImageWhenItCannotReplaceItself() async throws {
        try release()
        var copy = updater.running, shown: [URL] = []
        copy.place = URL(fileURLWithPath: "/System/Applications/Old.app")
        let stuck = Updater(running: copy, defaults: defaults, protocols: [FakeWeb.self])
        stuck.replace = { _, _, _ in XCTFail("It has no right to change that folder") }
        stuck.show = { shown.append($0) }
        await stuck.check()
        await stuck.install()
        XCTAssertEqual(shown.map(\.lastPathComponent), ["JunkDroid-1.0.1.dmg"])
        XCTAssertEqual(stuck.notice?.isProblem, true)
        try FileManager.default.removeItem(at: shown[0].deletingLastPathComponent())
    }

    func testTheOldOneStaysIfTheNewOneCannotBeCopied() throws {
        let files = FileManager.default
        let place = folder.appendingPathComponent("Place"), work = folder.appendingPathComponent("work"), new = work.appendingPathComponent("New")
        func content() -> String? { try? String(contentsOf: place.appendingPathComponent("version"), encoding: .utf8) }
        func swap() throws -> Int32 {
            try run("/bin/sh", ["-c", Updater.swap], ["OLD": "999999", "PLACE": place.path, "NEW": new.path, "FOLDER": work.path, "PATH": "/usr/bin:/bin"])
        }
        for directory in [place, new] { try files.createDirectory(at: directory, withIntermediateDirectories: true) }
        try Data("old".utf8).write(to: place.appendingPathComponent("version"))
        try Data().write(to: place.appendingPathComponent("gone in the new one"))
        try Data("new".utf8).write(to: new.appendingPathComponent("version"))
        XCTAssertEqual(try swap(), 0)
        XCTAssertEqual(content(), "new")
        XCTAssertEqual(try files.contentsOfDirectory(atPath: folder.path), ["Place"])
        XCTAssertEqual(try files.contentsOfDirectory(atPath: place.path), ["version"])
        // Now there is nothing to copy.
        XCTAssertEqual(try swap(), 0)
        XCTAssertEqual(content(), "new")
        XCTAssertEqual(try files.contentsOfDirectory(atPath: folder.path), ["Place"])
    }

    func testSaysHowItWentAfterwards() {
        updater.arrive()
        XCTAssertNil(updater.notice)
        defaults.set(10, forKey: "updating")
        updater.arrive()
        XCTAssertEqual(updater.notice, .init(text: "JunkDroid 1.0.0 is installed"))
        defaults.set(11, forKey: "updating")
        updater.arrive()
        XCTAssertEqual(updater.notice?.isProblem, true)
        XCTAssertNil(defaults.object(forKey: "updating"))
    }

    func testAnOwnBuildLooksNowhere() async {
        let own = Updater(running: .init(version: "1", build: 1, id: "x", place: folder, feed: nil, files: nil, key: ""), defaults: defaults, protocols: [FakeWeb.self])
        XCTAssertFalse(own.isAble)
        await own.check()
        XCTAssertNil(own.notice)
    }
}
