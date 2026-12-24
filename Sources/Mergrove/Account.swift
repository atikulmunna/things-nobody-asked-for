import AppKit

/// Whose login Mergrove uses, and signing in and out.
@MainActor @Observable
final class Account {
    /// How Mergrove gets its login. As long as you haven't chosen, it tries GitHub's command line tool.
    enum Access: String { case tool, own, none }
    enum SigningIn: Equatable { case asking, waiting(GitHubSignIn.Code), failed(String) }

    private(set) var access: Access? { didSet { defaults.set(access?.rawValue, forKey: "signIn") } }
    private(set) var signingIn: SigningIn?
    /// Whether you have to do something before GitHub answers.
    private(set) var needsSignIn = false
    /// Goes up when you sign in or out, which starts everything over.
    private(set) var session = 0
    /// Your name on GitHub, once GitHub has said it.
    var name: String?
    /// Called when another login takes over, with what went wrong on the way, if anything did.
    @ObservationIgnored var changed: (_ problem: String?) -> Void = { _ in }

    private let defaults: UserDefaults
    private let network: URLSessionConfiguration
    private let keychain: Keychain
    private let toolPath: String?
    private let gitHub: GitHubSignIn?
    @ObservationIgnored private var work: Task<Void, Never>?
    /// Just handed out by GitHub, so there is no need to ask the Keychain.
    @ObservationIgnored private var newLogin: Login?

    init(environment env: [String: String], defaults: UserDefaults, network: URLSessionConfiguration, keychain: Keychain) {
        self.defaults = defaults
        self.network = network
        self.keychain = keychain
        // MERGROVE_GH=/usr/bin/false acts as if the tool were signed out.
        toolPath = env["MERGROVE_GH"]
        let app = env["MERGROVE_CLIENT"] ?? Bundle.main.object(forInfoDictionaryKey: "GitHubClientID") as? String
        gitHub = app?.nonEmpty.map { GitHubSignIn(app: $0, network: network) }
        access = defaults.string(forKey: "signIn").flatMap(Access.init)
    }

    var canSignIn: Bool { gitHub != nil }
    func signIn() {
        guard let gitHub else { return }
        work?.cancel()
        signingIn = .asking
        work = Task {
            do {
                let code = try await gitHub.code()
                try Task.checkCancellation()
                signingIn = .waiting(code)
                let login = try await gitHub.approval(of: code)
                try Task.checkCancellation()
                let saved = await Task.detached { [keychain] in keychain.save(login) }.value
                newLogin = login
                start(over: .own, saved ? nil : "Your login couldn't be saved, so you'll be asked again next time")
                NSApplication.shared.activate()
            } catch {
                guard !Task.isCancelled else { return }
                signingIn = .failed((error as? GitHubError ?? .unreadable).message)
            }
        }
    }
    func cancelSignIn() { work?.cancel(); signingIn = nil }
    func useTool() { cancelSignIn(); start(over: .tool) }
    func signOut() {
        Task.detached { [keychain] in keychain.delete() }
        start(over: .none)
    }
    private func start(over choice: Access, _ problem: String? = nil) {
        access = choice
        signingIn = nil
        needsSignIn = choice == .none
        session += 1
        changed(problem)
    }

    /// The login stopped working while it was in use.
    func ended() { needsSignIn = true; session += 1 }
    /// After trying to connect: whether it takes you to go on, or only time.
    func tried(_ problem: GitHubError?) {
        needsSignIn = access == Access.none || problem == .noCLI || problem == .signedOut || problem == .loginEnded
    }

    func client() async throws -> GitHubClient { GitHubClient(try await logins(), config: network) }
    private func logins() async throws -> Logins {
        guard access == .own else { return Logins(Login(token: try await GitHubCLI.token(toolPath)), source: .tool(path: toolPath)) }
        guard let gitHub else { throw GitHubError.loginEnded }
        var login = newLogin
        newLogin = nil
        if login == nil { login = await Task.detached { [keychain] in keychain.load() }.value }
        guard let login else { throw GitHubError.loginEnded }
        return Logins(login, source: .own(gitHub) { [keychain] in keychain.save($0) })
    }
}
