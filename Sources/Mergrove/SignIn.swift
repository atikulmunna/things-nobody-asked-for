import Foundation
import Security

/// A login GitHub gave to Mergrove itself.
struct Login: Codable, Equatable, Sendable {
    var token: String
    /// New logins last eight hours. `refresh` buys the next one, and works only once.
    var expires: Date?
    var refresh: String?
}

/// GitHub's way in for apps without a website: you type a short code on github.com and approve it there.
struct GitHubSignIn: Sendable {
    struct Code: Decodable, Equatable, Sendable { let deviceCode: String, userCode: String, expiresIn: Double, interval: Double }
    private struct Answer: Decodable { let accessToken: String?, expiresIn: Double?, refreshToken: String?, error: String?, interval: Double? }

    static let page = URL(string: "https://github.com/login/device")!
    /// Repositories with their notifications, the teams that ask for your review, merging changes to workflows, and your private work in your year.
    static let access = "repo read:org workflow read:user"
    /// Names the app to GitHub. This isn't a secret, and the app doesn't have one.
    let app: String
    private let session: URLSession

    init(app: String, network: URLSessionConfiguration = .ephemeral) {
        self.app = app
        network.urlCache = nil
        network.timeoutIntervalForRequest = 20
        session = URLSession(configuration: network, delegate: NoRedirects(), delegateQueue: nil)
    }

    func code() async throws -> Code {
        let data = try await send("login/device/code", ["client_id": app, "scope": Self.access])
        if let code: Code = try? GitHubClient.decode(data) { return code }
        let error = (try? GitHubClient.decode(data) as Answer)?.error
        throw GitHubError.refused(error == "device_flow_disabled" ? "Signing in with a code is switched off for Mergrove on GitHub" : "GitHub didn't give out a code. Try again in a moment.")
    }

    /// Asks every few seconds whether you have approved, no faster than GitHub allows.
    func approval(of code: Code, pause: @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) async throws -> Login {
        var wait = max(code.interval, 1), left = code.expiresIn
        while left > 0 {
            try await pause(wait)
            left -= wait
            let answer: Answer
            do { answer = try await token(["device_code": code.deviceCode, "grant_type": "urn:ietf:params:oauth:grant-type:device_code"]) }
            catch GitHubError.offline { continue }
            if let login = login(answer) { return login }
            switch answer.error {
            case "authorization_pending": break
            case "slow_down": wait = max(answer.interval ?? 0, wait + 5)
            case "access_denied": throw GitHubError.refused("The request was declined on GitHub")
            case "expired_token": left = 0
            default: throw GitHubError.refused("GitHub didn't accept the code. Try again.")
            }
        }
        throw GitHubError.refused("The code ran out before it was approved")
    }

    func renew(_ refresh: String) async throws -> Login {
        guard let login = login(try await token(["refresh_token": refresh, "grant_type": "refresh_token"])) else { throw GitHubError.loginEnded }
        return login
    }

    private func login(_ answer: Answer) -> Login? {
        answer.accessToken.map { Login(token: $0, expires: answer.expiresIn.map { .now + $0 }, refresh: answer.refreshToken) }
    }
    private func token(_ fields: [String: String]) async throws -> Answer {
        try GitHubClient.decode(try await send("login/oauth/access_token", fields.merging(["client_id": app]) { a, _ in a }))
    }
    private func send(_ path: String, _ fields: [String: String]) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://github.com/\(path)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Mergrove", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONSerialization.data(withJSONObject: fields)
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch is CancellationError { throw CancellationError() }
        catch { throw GitHubError.offline }
        guard let code = (response as? HTTPURLResponse)?.statusCode, code < 500 else { throw GitHubError.offline }
        return data
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
}

/// Hands out the login in use, and gets the next one when it runs out.
actor Logins {
    enum Source: Sendable {
        /// Borrowed from GitHub's command line tool. It is kept in memory and never written anywhere.
        case tool(path: String?)
        /// Mergrove's own. `save` puts a new one in the Keychain.
        case own(GitHubSignIn, save: @Sendable (Login) -> Void)
        case fixed
    }
    private var login: Login
    private let source: Source
    private var renewal: Task<Login, any Error>?

    init(_ login: Login, source: Source) { self.login = login; self.source = source }

    /// What it means when GitHub turns the login down for good.
    nonisolated var ended: GitHubError { if case .own = source { .loginEnded } else { .signedOut } }

    func token() async throws -> String {
        guard let expires = login.expires, expires < .now + 300 else { return login.token }
        do { return try await renew(login.token) }
        // Still good for a few minutes, so a bad connection is no reason to stop.
        catch GitHubError.offline where expires > .now { return login.token }
    }

    /// Replaces a login that ran out or was turned down. Whoever asks meanwhile gets the same new one.
    func renew(_ old: String) async throws -> String {
        guard login.token == old else { return login.token }
        // On its own, so a page that closes can't cut it off: the old key is used up the moment GitHub answers.
        let task = renewal ?? Task { [login, source] in
            switch source {
            case .fixed: throw GitHubError.signedOut
            case .tool(let path):
                let token = try await GitHubCLI.token(path)
                guard token != login.token else { throw GitHubError.signedOut }
                return Login(token: token)
            case .own(let gitHub, let save):
                guard let refresh = login.refresh else { throw GitHubError.loginEnded }
                let new = try await gitHub.renew(refresh)
                save(new)
                return new
            }
        }
        renewal = task
        defer { renewal = nil }
        login = try await task.value
        return login.token
    }
}

/// Keeps Mergrove's own login where Mac apps keep passwords.
struct Keychain: Sendable {
    var service = "dev.local.Mergrove"
    private var item: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "github.com"] }

    @discardableResult func save(_ login: Login) -> Bool {
        guard let data = try? JSONEncoder().encode(login) else { return false }
        let status = SecItemUpdate(item as CFDictionary, [kSecValueData: data] as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(item.merging([kSecValueData: data, kSecAttrLabel: "Mergrove login for GitHub"]) { a, _ in a } as CFDictionary, nil) == errSecSuccess
    }
    func load() -> Login? {
        var found: CFTypeRef?
        guard SecItemCopyMatching(item.merging([kSecReturnData: true]) { a, _ in a } as CFDictionary, &found) == errSecSuccess else { return nil }
        return (found as? Data).flatMap { try? JSONDecoder().decode(Login.self, from: $0) }
    }
    func delete() {
        // A newer copy of the app may not delete what an older one saved, but it may empty it.
        if SecItemDelete(item as CFDictionary) != errSecSuccess { SecItemUpdate(item as CFDictionary, [kSecValueData: Data()] as CFDictionary) }
    }
}
