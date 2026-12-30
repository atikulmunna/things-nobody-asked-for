import Darwin
import XCTest
@testable import JunkDroidCore

/// Talks to a stand-in Docker on a socket of its own. The real Docker is never contacted.
final class DockerTests: XCTestCase {
    /// Answers each connection with the next canned answer and remembers what was asked.
    private final class FakeDocker: @unchecked Sendable {
        let path = "/tmp/junkdroid-test-\(getpid())-\(UInt32.random(in: 0..<UInt32.max)).sock"
        private let line: Int32
        private let lock = NSLock()
        private var asked: [String] = []
        var requests: [String] { lock.withLock { asked } }

        init(_ answers: [String]) {
            line = socket(AF_UNIX, SOCK_STREAM, 0)
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
            _ = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(line, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            listen(line, 4)
            Thread.detachNewThread { [self] in
                for answer in answers {
                    let caller = accept(line, nil, nil)
                    guard caller >= 0 else { return }
                    var buffer = [UInt8](repeating: 0, count: 4096)
                    let count = read(caller, &buffer, buffer.count)
                    let text = String(decoding: buffer[0..<max(0, count)], as: UTF8.self)
                    lock.withLock { asked.append(String(text.prefix { $0 != "\r\n" })) }
                    // In two pieces, as real answers can arrive.
                    let bytes = Array(answer.utf8)
                    _ = write(caller, bytes, bytes.count / 2)
                    usleep(20_000)
                    _ = bytes[(bytes.count / 2)...].withUnsafeBytes { write(caller, $0.baseAddress, $0.count) }
                    close(caller)
                }
            }
        }

        deinit {
            close(line)
            unlink(path)
        }
    }

    private func answer(_ body: String, status: String = "200 OK") -> String {
        "HTTP/1.0 \(status)\r\nContent-Type: application/json\r\n\r\n\(body)"
    }

    func testCountsOnlyWhatClearingRemoves() {
        let docker = FakeDocker([answer("""
        {"LayersSize": 999999, "Images": null, "BuildCache": [
          {"ID": "a", "Type": "regular", "InUse": false, "Shared": false, "Size": 1000},
          {"ID": "b", "Type": "exec.cachemount", "InUse": false, "Shared": false, "Size": 200},
          {"ID": "c", "Type": "regular", "InUse": true, "Shared": false, "Size": 5000},
          {"ID": "d", "Type": "regular", "InUse": false, "Shared": true, "Size": 7000},
          {"ID": "e", "Type": "internal", "InUse": false, "Shared": false, "Size": 9000}
        ]}
        """)])
        XCTAssertEqual(DockerCache(sockets: [(.docker, docker.path)]).check(), .ready(unused: 1200, in: .docker))
        XCTAssertEqual(docker.requests, ["GET /v1.44/system/df?type=build-cache HTTP/1.0"])
    }

    func testNoBuildCache() {
        let docker = FakeDocker([answer(#"{"BuildCache": null}"#), answer("{}")])
        let cache = DockerCache(sockets: [(.docker, docker.path)])
        XCTAssertEqual(cache.check(), .ready(unused: 0, in: .docker))
        XCTAssertEqual(cache.check(), .ready(unused: 0, in: .docker))
    }

    func testClearingAsksForTheBuildCacheAndNothingElse() {
        let docker = FakeDocker([answer(#"{"CachesDeleted": ["a", "b"], "SpaceReclaimed": 1200}"#)])
        XCTAssertEqual(DockerCache(sockets: [(.docker, docker.path)]).clear(in: .docker), .success(1200))
        XCTAssertEqual(docker.requests, ["POST /v1.44/build/prune HTTP/1.0"], "No \"all\", and no images, containers or volumes")
    }

    func testDockerNotRunning() {
        let cache = DockerCache(sockets: [(.docker, "/tmp/junkdroid-no-such.sock"), (.orbStack, "/tmp/" + String(repeating: "x", count: 200))])
        XCTAssertEqual(cache.check(), .notRunning)
        XCTAssertEqual(cache.clear(in: .docker), .failure(.noAnswer))
    }

    func testDockersComplaintsArePassedOn() {
        let docker = FakeDocker([answer(#"{"message": "client version 1.44 is too new"}"#, status: "400 Bad Request"),
                                 answer("oops", status: "500 Internal Server Error"), answer("not json"), ""])
        let cache = DockerCache(sockets: [(.docker, docker.path)])
        XCTAssertEqual(cache.check(), .failed("client version 1.44 is too new", in: .docker))
        XCTAssertEqual(cache.clear(in: .docker), .failure(.message("Docker answered with error 500")))
        XCTAssertEqual(cache.check(), .failed("Docker's answer made no sense", in: .docker))
        XCTAssertEqual(cache.clear(in: .docker), .failure(.message("Docker hung up")))
    }

    func testOrbStackAnswersWhenDockerIsClosed() {
        let orbStack = FakeDocker([answer(#"{"BuildCache": [{"Type": "regular", "Size": 5}]}"#), answer(#"{"SpaceReclaimed": 5}"#)])
        let cache = DockerCache(sockets: [(.docker, "/tmp/junkdroid-no-such.sock"), (.orbStack, orbStack.path)])
        XCTAssertEqual(cache.check(), .ready(unused: 5, in: .orbStack))
        XCTAssertEqual(cache.clear(in: .docker), .failure(.noAnswer), "Never clears an engine other than the one asked for")
        XCTAssertEqual(orbStack.requests.count, 1)
        XCTAssertEqual(cache.clear(in: .orbStack), .success(5))
    }

    func testOnlyLocalSocketsAreUsed() {
        let cache = DockerCache(home: URL(fileURLWithPath: "/Users/someone"))
        XCTAssertEqual(cache.sockets.map(\.path), [".docker/run", ".orbstack/run", ".rd", ".colima/default", ".config/colima/default"].map { "/Users/someone/\($0)/docker.sock" })
        XCTAssertEqual(Set(cache.sockets.map(\.engine)), Set(DockerCache.Engine.allCases))
    }

    func testFindsWhatIsInstalled() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("junkdroid-engines-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        func installed(_ ids: Set<String>) -> [DockerCache.Engine] { DockerCache.Engine.installed(among: ids, home: home) }
        XCTAssertEqual(installed(["org.mozilla.firefox"]), [])
        XCTAssertEqual(installed(["dev.kdrag0n.MacVirt"]), [.orbStack])
        XCTAssertEqual(installed(["io.rancherdesktop.app", "com.docker.docker"]), [.docker, .rancher])
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".colima"), withIntermediateDirectories: true)
        XCTAssertEqual(installed([]), [.colima], "A command-line tool, known by its folder")
    }
}
