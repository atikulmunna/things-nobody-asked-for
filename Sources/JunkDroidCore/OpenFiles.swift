import Darwin
import Foundation

/// Which running programs use which files. Apps announce themselves to macOS, but command-line tools
/// and background helpers don't, so this asks the kernel: where each program is, what it was started
/// with, its working folder and the files it has open.
public struct OpenFiles: Sendable {
    struct Use: Sendable {
        var user: ProgramNames.User
        var path: String
    }
    var uses: [Use]

    public static let none = OpenFiles(uses: [])

    /// What is using `url` or something in it, as something to close: "Claude Code (4 open)".
    public func user(of url: URL) -> String? {
        let paths = Set([url.path, url.realPath])
        let users = uses.filter { use in paths.contains { use.path == $0 || use.path.hasPrefix($0 + "/") } }.map(\.user)
        let names = Dictionary(grouping: users, by: \.name).map { name, users in
            let copies = Set(users.map(\.process)).count
            return copies > 1 ? "\(name) (\(copies) open)" : name
        }.sorted()
        return names.count > 2 ? "\(names[0]), \(names[1]) and \(names.count - 2) more" : names.isEmpty ? nil : names.joined(separator: " and ")
    }

    /// Looks at every program this user can see, except JunkDroid.
    public static func now() -> OpenFiles {
        var uses: [Use] = []
        // Read once: many processes share the same parents.
        let pids = Set(pids().filter { $0 > 0 })
        let programs = Dictionary(uniqueKeysWithValues: pids.map { ($0, program(of: $0)) })
        let parents = Dictionary(uniqueKeysWithValues: pids.map { ($0, parent(of: $0)) })
        let names = ProgramNames(program: { programs[$0] ?? nil }, parent: { parents[$0] ?? 0 })
        for pid in pids where pid != getpid() {
            var paths = Set<String>()
            if let program = programs[pid] ?? nil { paths.insert(program) }
            paths.formUnion(arguments(of: pid))
            if let folder = workingFolder(of: pid) { paths.insert(folder) }
            paths.formUnion(openFiles(of: pid))
            guard !paths.isEmpty else { continue }
            let user = names.user(for: pid)
            uses += paths.map { Use(user: user, path: $0) }
        }
        return OpenFiles(uses: uses)
    }

    private static func pids() -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        return Array(pids.prefix(Int(max(0, count))))
    }

    private static func program(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }

    private static func parent(of pid: pid_t) -> pid_t {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size ? pid_t(info.pbsi_ppid) : 0
    }

    private static func string<T>(from tuple: T) -> String {
        withUnsafeBytes(of: tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    private static func workingFolder(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = string(from: info.pvi_cdir.vip_path)
        return path.count > 1 ? path : nil
    }

    private static func openFiles(of pid: pid_t) -> [String] {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return [] }
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / MemoryLayout<proc_fdinfo>.stride + 16)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * MemoryLayout<proc_fdinfo>.stride))
        return files.prefix(Int(max(0, filled)) / MemoryLayout<proc_fdinfo>.stride).compactMap { file in
            guard file.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) else { return nil }
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { return nil }
            let path = string(from: info.pvip.vip_path)
            return path.isEmpty ? nil : path
        }
    }

    /// The absolute paths on its command line. A script's interpreter is the program; the script is here.
    private static func arguments(of pid: pid_t) -> [String] {
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return [] }
        // argc, the program's path, padding, then argc strings. The environment follows; leave that alone.
        let count = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        let strings = buffer[4..<size].split(separator: 0, omittingEmptySubsequences: true).prefix(count + 1)
        return strings.map { String(decoding: $0, as: UTF8.self) }.filter { $0.hasPrefix("/") }
    }
}

/// Turns a process into something a person can go and close. "python3.14" says nothing; the app that
/// started it does.
struct ProgramNames {
    struct User: Hashable, Sendable {
        var name: String
        /// The app's own first process, so one app with many helpers counts once.
        var process: pid_t
    }

    var program: (pid_t) -> String?
    var parent: (pid_t) -> pid_t

    func user(for pid: pid_t) -> User {
        let own = program(pid).map(Self.name(of:)) ?? "another program"
        var throughShell = false
        for ancestor in [pid] + ancestors(of: pid) {
            guard let path = program(ancestor) else { continue }
            let name = Self.name(of: path)
            if Self.isShell(name) {
                // Someone typed it, so what they typed matters as well as where. A shell using files itself is just a shell.
                if ancestor == pid { return User(name: own, process: pid) }
                throughShell = true
            } else if !Self.isRunner(name) {
                return throughShell ? User(name: "\(own) in \(name)", process: pid) : User(name: name, process: first(name, from: ancestor))
            }
        }
        return User(name: own, process: pid)
    }

    /// Nearest first, without launchd, which starts everything.
    private func ancestors(of pid: pid_t) -> [pid_t] {
        var chain: [pid_t] = []
        var next = parent(pid)
        while next > 1, chain.count < 32, !chain.contains(next) {
            chain.append(next)
            next = parent(next)
        }
        return chain
    }

    private func first(_ name: String, from pid: pid_t) -> pid_t {
        ancestors(of: pid).prefix { program($0).map(Self.name(of:)) == name }.last ?? pid
    }

    /// The outermost app a program belongs to, or its file name.
    static func name(of path: String) -> String {
        let parts = path.split(separator: "/").map(String.init)
        // Its program sits in an app of its own or in a file named by version.
        if parts.last == "claude" || path.contains("/share/claude/versions/") { return "Claude Code" }
        // Xcode's command-line tools run without Xcode being open.
        if !path.contains(".app/Contents/Developer/"), let app = parts.first(where: { $0.hasSuffix(".app") }) { return String(app.dropLast(4)) }
        return parts.last ?? path
    }

    private static func isShell(_ name: String) -> Bool {
        ["sh", "bash", "zsh", "fish", "dash", "tcsh", "csh", "ksh", "nu", "login"].contains(name)
    }

    /// Programs that only run other programs' code.
    private static func isRunner(_ name: String) -> Bool {
        let plain = name.lowercased().prefix { !$0.isNumber && $0 != "." && $0 != "-" }
        return ["python", "pythonw", "node", "uv", "uvx", "npm", "npx", "pnpm", "yarn", "bun", "bunx", "deno", "ruby", "perl", "java", "php",
                "env", "pipx", "caffeinate", "sudo", "xargs"].contains(String(plain))
    }
}
