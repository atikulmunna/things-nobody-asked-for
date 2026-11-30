import Foundation

/// The user's login shell and the environment it starts with.
enum Shell {
    /// The shell chosen in Users & Groups (Advanced Options), falling back to zsh.
    static let path: String = {
        if let entry = getpwuid(getuid()), let raw = entry.pointee.pw_shell {
            let shell = String(cString: raw)
            if FileManager.default.isExecutableFile(atPath: shell) { return shell }
        }
        return "/bin/zsh"
    }()

    static var name: String { (path as NSString).lastPathComponent }

    /// Started as a login shell ("-zsh"), like Terminal does, so profiles and PATH set-up run.
    static var loginName: String { "-" + name }

    /// A fresh login environment, like Terminal gives its shells. Nothing else is inherited from
    /// whatever launched GlassTerm: a shell, an IDE or an agent such as Claude Code would otherwise
    /// leak its session variables (and tokens) into every terminal.
    static func environment() -> [String] {
        let inherited = ProcessInfo.processInfo.environment
        var env: [String: String] = [:]
        let kept = ["SSH_AUTH_SOCK", "__CF_USER_TEXT_ENCODING", "COMMAND_MODE", "LANG"]
            + inherited.keys.filter { $0.hasPrefix("LC_") }
        for key in kept {
            if let value = inherited[key] { env[key] = value }
        }
        env["HOME"] = NSHomeDirectory()
        env["USER"] = NSUserName()
        env["LOGNAME"] = NSUserName()
        env["TMPDIR"] = userTemporaryDirectory
        // The login shell adds /etc/paths (path_helper) and whatever your profile adds.
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        env["SHELL"] = path
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "macToys"
        env["TERM_PROGRAM_VERSION"] = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        if env["LANG"] == nil { env["LANG"] = locale }
        return env.map { "\($0.key)=\($0.value)" }.sorted()
    }

    /// The per-user temporary folder (/var/folders/…/T/), as a login session has it.
    private static var userTemporaryDirectory: String {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
        return length > 0 ? String(cString: buffer) : NSTemporaryDirectory()
    }

    /// The system language as a UTF-8 locale the C library knows, else en_US.UTF-8.
    private static var locale: String {
        if let language = Locale.current.language.languageCode?.identifier,
           let region = Locale.current.region?.identifier {
            let candidate = "\(language)_\(region).UTF-8"
            if FileManager.default.fileExists(atPath: "/usr/share/locale/\(candidate)") { return candidate }
        }
        return "en_US.UTF-8"
    }
}
