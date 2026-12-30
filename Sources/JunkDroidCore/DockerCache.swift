import Darwin
import Foundation

/// Docker's unused build cache, which lives inside Docker's own disk file where nothing else can reach it.
///
/// This talks to the Docker engine on this Mac through its local socket. The `docker` command isn't used
/// on purpose: it follows whichever context and builder are selected, which can be another machine.
/// Only two requests exist here, listing the build cache and clearing its unused part. Images,
/// containers and volumes are out of reach.
public struct DockerCache: Sendable {
    /// What runs the Docker engine on a Mac, by the names people know them by. Podman and Apple's
    /// container tool aren't here: their engines are their own and don't keep a Docker build cache.
    public enum Engine: String, CaseIterable, Sendable {
        case docker = "Docker", orbStack = "OrbStack", rancher = "Rancher Desktop", colima = "Colima"

        /// nil for Colima, a command-line tool.
        public var bundleID: String? {
            switch self {
            case .docker: "com.docker.docker"
            case .orbStack: "dev.kdrag0n.MacVirt"
            case .rancher: "io.rancherdesktop.app"
            case .colima: nil
            }
        }

        /// Where the engine listens, inside the home folder.
        var sockets: [String] {
            switch self {
            case .docker: [".docker/run/docker.sock"]
            case .orbStack: [".orbstack/run/docker.sock"]
            case .rancher: [".rd/docker.sock"]
            case .colima: [".colima/default/docker.sock", ".config/colima/default/docker.sock"]
            }
        }

        public static func installed(among bundleIDs: Set<String>, home: URL) -> [Engine] {
            allCases.filter { engine in
                if let id = engine.bundleID { return bundleIDs.contains(id) }
                return [".colima", ".config/colima"].contains { access(home.appendingPathComponent($0).path, F_OK) == 0 }
            }
        }
    }

    public enum State: Equatable, Sendable {
        /// No engine is answering, which mostly means the app isn't open.
        case notRunning
        case ready(unused: Int64, in: Engine)
        case failed(String, in: Engine)
    }

    /// Engine API 1.44: Docker 25 and later. Newer versions report disk use in another format.
    private static let api = "/v1.44"
    static let listRequest = "GET \(api)/system/df?type=build-cache"
    /// Without "all", Docker keeps the parts that images share.
    static let clearRequest = "POST \(api)/build/prune"

    var sockets: [(engine: Engine, path: String)]

    public init(home: URL) {
        sockets = Engine.allCases.flatMap { engine in engine.sockets.map { (engine, home.appendingPathComponent($0).path) } }
    }

    init(sockets: [(engine: Engine, path: String)]) { self.sockets = sockets }

    /// How much could be cleared. Changes nothing.
    public func check() -> State {
        for (engine, socket) in sockets {
            switch Self.send(Self.listRequest, to: socket, of: engine, timeout: 20) {
            case .failure(.noAnswer): continue
            case .failure(.message(let message)): return .failed(message, in: engine)
            case .success(let body):
                guard let list = try? JSONDecoder().decode(DiskUse.self, from: body) else { return .failed("\(engine.rawValue)'s answer made no sense", in: engine) }
                return .ready(unused: list.unused, in: engine)
            }
        }
        return .notRunning
    }

    /// Deletes the unused build cache for good and returns the bytes the engine says it freed. Only `engine`
    /// is asked, the one the user saw the size of, even if it has closed since and another one answers.
    public func clear(in engine: Engine) -> Result<Int64, Problem> {
        for (_, socket) in sockets.filter({ $0.engine == engine }) {
            switch Self.send(Self.clearRequest, to: socket, of: engine, timeout: 600) {
            case .failure(.noAnswer): continue
            case .failure(let problem): return .failure(problem)
            case .success(let body):
                guard let result = try? JSONDecoder().decode(Cleared.self, from: body) else { return .failure(.message("\(engine.rawValue)'s answer made no sense")) }
                return .success(result.SpaceReclaimed ?? 0)
            }
        }
        return .failure(.noAnswer)
    }

    public enum Problem: Error, Equatable, Sendable {
        case noAnswer
        case message(String)

        public var text: String {
            switch self {
            case .noAnswer: "It isn't running any more"
            case .message(let message): message
            }
        }
    }

    // MARK: Answers

    private struct DiskUse: Decodable {
        struct Record: Decodable {
            var `Type`: String?
            var InUse: Bool?
            var Shared: Bool?
            var Size: Int64?
        }
        var BuildCache: [Record]?

        /// What the clear request removes: nothing in use, shared with an image, or internal to the builder.
        var unused: Int64 {
            (BuildCache ?? []).filter { $0.InUse != true && $0.Shared != true && !["internal", "frontend"].contains($0.Type ?? "") }
                .reduce(0) { $0 + max(0, $1.Size ?? 0) }
        }
    }

    private struct Cleared: Decodable { var SpaceReclaimed: Int64? }
    private struct Complaint: Decodable { var message: String }

    // MARK: Socket

    /// One HTTP request over a local socket. HTTP/1.0 keeps the answer in one piece and closes the line after it.
    private static func send(_ request: String, to path: String, of engine: Engine, timeout: Int) -> Result<Data, Problem> {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return .failure(.noAnswer) }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }

        let line = socket(AF_UNIX, SOCK_STREAM, 0)
        guard line >= 0 else { return .failure(.noAnswer) }
        defer { close(line) }
        var on: Int32 = 1
        setsockopt(line, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var limit = timeval(tv_sec: timeout, tv_usec: 0)
        for option in [SO_RCVTIMEO, SO_SNDTIMEO] { setsockopt(line, SOL_SOCKET, option, &limit, socklen_t(MemoryLayout<timeval>.size)) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(line, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { return .failure(.noAnswer) }

        let message = Array("\(request) HTTP/1.0\r\nHost: docker\r\nContent-Length: 0\r\n\r\n".utf8)
        guard write(line, message, message.count) == message.count else { return .failure(.message("\(engine.rawValue) hung up")) }

        var answer = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = read(line, &buffer, buffer.count)
            if count == 0 { break }
            if count < 0 {
                if errno == EINTR { continue }
                return .failure(.message(errno == EAGAIN ? "\(engine.rawValue) is taking too long. It may still be working on it" : "\(engine.rawValue) hung up"))
            }
            answer.append(contentsOf: buffer[0..<count])
            if answer.count > 64 << 20 { return .failure(.message("\(engine.rawValue)'s answer was too long")) }
        }
        guard let gap = answer.range(of: Data("\r\n\r\n".utf8)),
              let status = String(data: answer[..<gap.lowerBound], encoding: .utf8)?.split(separator: " ").dropFirst().first.flatMap({ Int($0) })
        else { return .failure(.message("\(engine.rawValue) hung up")) }
        let body = Data(answer[gap.upperBound...])
        guard status == 200 else {
            return .failure(.message((try? JSONDecoder().decode(Complaint.self, from: body))?.message ?? "\(engine.rawValue) answered with error \(status)"))
        }
        return .success(body)
    }
}
