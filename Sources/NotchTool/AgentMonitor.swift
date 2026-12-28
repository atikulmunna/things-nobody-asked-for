import SwiftUI

/// What a coding agent is doing right now.
enum AgentPhase: String, Equatable {
    case thinking, editing, running, reading, searching, done, idle

    var title: String {
        switch self {
        case .thinking: "Thinking"
        case .editing: "Editing"
        case .running: "Running"
        case .reading: "Reading"
        case .searching: "Searching"
        case .done: "Done"
        case .idle: "Idle"
        }
    }

    var symbol: String {
        switch self {
        case .thinking: "brain"
        case .editing: "pencil"
        case .running: "terminal.fill"
        case .reading: "doc.text.magnifyingglass"
        case .searching: "magnifyingglass"
        case .done: "checkmark.circle.fill"
        case .idle: "moon.zzz.fill"
        }
    }

    var color: Color {
        switch self {
        case .thinking: Color(red: 0.72, green: 0.56, blue: 1.0)
        case .editing: Color(red: 0.36, green: 0.86, blue: 0.56)
        case .running: Color(red: 1.0, green: 0.66, blue: 0.30)
        case .reading: Color(red: 0.40, green: 0.80, blue: 1.0)
        case .searching: Color(red: 0.52, green: 0.64, blue: 1.0)
        case .done: Color(red: 0.30, green: 0.90, blue: 0.62)
        case .idle: Color.gray
        }
    }

    var isWorking: Bool { self != .done && self != .idle }

    static func forTool(_ name: String) -> AgentPhase {
        switch name {
        case "Edit", "MultiEdit", "Write", "NotebookEdit": .editing
        case "Bash", "BashOutput", "KillShell", "KillBash": .running
        case "Read", "NotebookRead": .reading
        case "Grep", "Glob", "WebSearch", "WebFetch", "ToolSearch": .searching
        default: .thinking
        }
    }
}

/// Which coding agent a session belongs to. The notch's agents page shows one at a time; a
/// two-finger swipe there switches.
enum AgentProvider: String, Equatable {
    case claude, codex

    var name: String { self == .claude ? "Claude Code" : "Codex" }
    var other: AgentProvider { self == .claude ? .codex : .claude }
}

struct AgentSession: Identifiable, Equatable {
    let id: String
    let title: String
    let project: String
    let model: String?
    let phase: AgentPhase
    let action: String
    let steps: Int
    let filesEdited: Int
    let updated: Date
    var provider: AgentProvider = .claude

    var isWorking: Bool { phase.isWorking }

    /// "Opus 5.5" or "GPT-6.3 Astra".
    var modelName: String? { provider == .codex ? codexModelDisplayName : modelDisplayName }
}

/// Live Claude Code activity, read from the session transcripts in `~/.claude*/projects`.
///
/// Read-only: nothing is installed into Claude Code. A session is listed while its transcript
/// changed in the last 20 minutes. Transcripts are read incrementally, so large ones are parsed
/// once and then only their new lines.
@MainActor
final class AgentMonitor: ObservableObject {
    /// Claude Code sessions.
    @Published private(set) var sessions: [AgentSession] = []
    /// Codex sessions, and its plan limits.
    @Published private(set) var codexSessions: [AgentSession] = []
    @Published private(set) var codexLimits: CodexLimits?
    /// Set for a few seconds when a session finishes, to play the completion animation.
    @Published private(set) var completion: AgentSession?

    /// Working sessions of either agent.
    var workingCount: Int { sessions.filter(\.isWorking).count + codexSessions.filter(\.isWorking).count }

    func sessions(for provider: AgentProvider) -> [AgentSession] { provider == .claude ? sessions : codexSessions }
    func workingCount(for provider: AgentProvider) -> Int { sessions(for: provider).filter(\.isWorking).count }

    /// Refresh faster while the Agents page is on screen.
    var fastMode = false {
        didSet { if fastMode != oldValue { schedule(); if fastMode { refresh() } } }
    }

    private let scanner = TranscriptScanner()
    private let codexScanner = CodexScanner()
    private let queue = DispatchQueue(label: "GlassNotch.Agents", qos: .utility)
    private var timer: Timer?
    private var scanning = false
    private var completionTask: Task<Void, Never>?
    private var events: FSEventStreamRef?
    private var watchedRoots: [String] = []
    /// Folders that changed while a scan was running (nil inside: scan everything).
    private var pending: Set<String>?? = .none

    func start() {
        watch()
        schedule()
        refresh()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        unwatch()
    }

    /// File-system events start a scan when a transcript changes (see `watch`). This timer only
    /// catches what they can't: a session going idle after quiet minutes, a new ~/.claude* folder.
    private func schedule() {
        timer?.invalidate()
        let timer = Timer(timeInterval: fastMode ? 5 : 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.watch()
                self?.refresh()
            }
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Full scan, or with `changed`, just those folders.
    func refresh(changed: Set<String>? = nil) {
        guard !scanning else {
            // Remember what changed meanwhile and scan it right after.
            switch pending {
            case .none: pending = .some(changed)
            case .some(let earlier?): pending = .some(changed.map { earlier.union($0) })
            case .some(nil): break
            }
            return
        }
        scanning = true
        let scanner = self.scanner, codexScanner = self.codexScanner
        // File events name what changed: Codex's folder and Claude's are scanned only when touched.
        let codexRoot = CodexScanner.root
        let claudeChanged = changed?.filter { !$0.hasPrefix(codexRoot) }
        let scanClaude = changed == nil || claudeChanged?.isEmpty == false
        let scanCodex = changed == nil || changed?.contains { $0.hasPrefix(codexRoot) } == true
        queue.async { [weak self] in
            let result = scanClaude ? scanner.scan(changed: claudeChanged) : nil
            let codex = scanCodex ? codexScanner.scan() : nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.apply(result, codex: codex)
                    if let self, case .some(let next) = self.pending {
                        self.pending = .none
                        self.refresh(changed: next)
                    }
                }
            }
        }
    }

    /// Listens for changes under the transcript folders, a second at a time.
    private func watch() {
        let roots = TranscriptScanner.rootPaths() + (FileManager.default.fileExists(atPath: CodexScanner.root) ? [CodexScanner.root] : [])
        guard roots != watchedRoots else { return }
        unwatch()
        watchedRoots = roots
        guard !roots.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info else { return }
            let monitor = Unmanaged<AgentMonitor>.fromOpaque(info).takeUnretainedValue()
            let changed = Set((Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []).prefix(count))
            MainActor.assumeIsolated { monitor.refresh(changed: changed) }
        }
        guard let stream = FSEventStreamCreate(nil, callback, &context, roots as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0,
                                               FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes)) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        events = stream
    }

    private func unwatch() {
        if let events {
            FSEventStreamStop(events)
            FSEventStreamInvalidate(events)
            FSEventStreamRelease(events)
        }
        events = nil
        watchedRoots = []
    }

    private func apply(_ claude: [AgentSession]?, codex: (sessions: [AgentSession], limits: CodexLimits?)?) {
        scanning = false
        let wasWorking = Set((sessions + codexSessions).filter(\.isWorking).map(\.id))
        let result = claude ?? sessions
        let codexResult = codex?.sessions ?? codexSessions
        if let finished = (result + codexResult).first(where: { $0.phase == .done && wasWorking.contains($0.id) }) {
            completion = finished
            completionTask?.cancel()
            completionTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                self?.completion = nil
            }
        }
        if notchTracing {
            let working = result.filter(\.isWorking).map(\.title)
            if working != sessions.filter(\.isWorking).map(\.title) {
                notchTrace("agents: working: \(working.isEmpty ? "none" : working.joined(separator: ", "))")
            }
        }
        if result != sessions { sessions = result }
        if codexResult != codexSessions { codexSessions = codexResult }
        if let limits = codex?.limits, limits != codexLimits { codexLimits = limits }
    }
}

/// Reads transcripts on a background queue, keeping per-file parse state between scans.
final class TranscriptScanner: @unchecked Sendable {
    private final class FileState {
        var offset: UInt64 = 0
        var partial = Data()
        var size = 0
        var modified = Date.distantPast
        var title: String?
        var cwd: String?
        var model: String?
        var phase: AgentPhase = .idle
        var action = ""
        var steps = 0
        var editedFiles = Set<String>()
        var sawEntry = false
        /// Timestamp of the last user or assistant entry. Claude Code also appends bookkeeping
        /// (costs, routes, titles), even as it quits, so the file's date says little.
        var lastEntry: String?
    }

    /// Project folders that have had a Claude Code process in them since launch.
    private var seenRunning = Set<String>()

    private var states: [URL: FileState] = [:]
    private let window: TimeInterval = 20 * 60

    private struct Listed {
        var url: URL
        var modified: Date
        var size: Int
    }
    /// Transcripts per project folder (resolved path), kept between scans.
    private var listing: [String: [Listed]] = [:]
    private var roots: [String] = []

    /// The `~/.claude*/projects` folders, resolved.
    static func rootPaths() -> [String] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        return ((try? fm.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(".claude") }
            .map { $0.appendingPathComponent("projects").resolvingSymlinksInPath().path }
            .filter { fm.fileExists(atPath: $0) }
            .sorted()
    }

    /// Reads what changed. `changed` holds folders reported by file-system events: only those are
    /// listed again. nil (or a folder that isn't a known project, like a new one) lists everything.
    func scan(changed: Set<String>? = nil) -> [AgentSession] {
        let now = Date()
        var full = changed == nil || listing.isEmpty
        if !full, let changed {
            for path in changed {
                guard let project = projectFolder(containing: path) else { full = true; break }
                listing[project] = list(project)
            }
        }
        if full {
            roots = Self.rootPaths()
            listing = [:]
            let fm = FileManager.default
            for root in roots {
                guard let projects = try? fm.contentsOfDirectory(atPath: root) else { continue }
                for name in projects {
                    let project = URL(fileURLWithPath: root).appendingPathComponent(name).resolvingSymlinksInPath().path
                    listing[project] = list(project)
                }
            }
        }

        // Newest transcript per session id (config folders can link to the same files).
        var newest: [String: (url: URL, modified: Date, size: Int)] = [:]
        for files in listing.values {
            for file in files where now.timeIntervalSince(file.modified) < window {
                let id = file.url.deletingPathExtension().lastPathComponent
                if let existing = newest[id], existing.modified >= file.modified { continue }
                newest[id] = (file.url, file.modified, file.size)
            }
        }

        let running = ClaudeProcesses.projectFolders()
        seenRunning.formUnion(running)
        var sessions: [AgentSession] = []
        var live = Set<URL>()
        for (id, entry) in newest {
            live.insert(entry.url)
            let state = states[entry.url] ?? FileState()
            states[entry.url] = state
            if state.size != entry.size || state.modified != entry.modified {
                read(entry.url, into: state)
                state.size = entry.size
                state.modified = entry.modified
            }
            guard state.sawEntry else { continue }
            sessions.append(session(id: id, state: state, now: now,
                                    folder: entry.url.deletingLastPathComponent().lastPathComponent, running: running))
        }
        states = states.filter { live.contains($0.key) }

        return sessions.sorted { a, b in
            if a.isWorking != b.isWorking { return a.isWorking }
            return a.updated > b.updated
        }
    }

    private func list(_ project: String) -> [Listed] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: project, isDirectory: true),
                                                                        includingPropertiesForKeys: Array(keys)) else { return [] }
        return files.compactMap { file in
            guard file.pathExtension == "jsonl", let values = try? file.resourceValues(forKeys: keys),
                  let modified = values.contentModificationDate else { return nil }
            return Listed(url: file, modified: modified, size: values.fileSize ?? 0)
        }
    }

    /// The project folder an event path is in (the path itself, or a folder inside it), or nil for a
    /// root or a folder not seen before.
    private func projectFolder(containing path: String) -> String? {
        let path = path.hasSuffix("/") ? String(path.dropLast()) : path
        if listing[path] != nil { return path }
        for root in roots where path.hasPrefix(root + "/") {
            let first = path.dropFirst(root.count + 1).split(separator: "/").first.map(String.init) ?? ""
            let project = root + "/" + first
            return listing[project] != nil ? project : nil
        }
        return nil
    }

    private func session(id: String, state: FileState, now: Date, folder: String, running: Set<String>) -> AgentSession {
        let project = state.cwd.map { ($0 as NSString).lastPathComponent } ?? "Claude Code"
        var phase = state.phase
        var action = state.action
        let quiet = now.timeIntervalSince(state.lastEntry.flatMap(Self.date) ?? state.modified)
        // Working only while Claude Code runs in that folder. Sessions that can't be matched to a
        // process (the desktop app, say) get a minute since their last entry instead. And any
        // session quiet for a long time is idle: it was closed mid-task, or is stuck.
        let closed = !running.contains(folder) && (seenRunning.contains(folder) || quiet > 60)
        if phase.isWorking, closed || quiet > 10 * 60 {
            phase = .idle
            action = "Idle"
        }
        return AgentSession(id: id, title: state.title ?? project, project: project, model: state.model,
                            phase: phase, action: action, steps: state.steps,
                            filesEdited: state.editedFiles.count, updated: state.modified)
    }

    private static let timestampFormat: ISO8601DateFormatter = {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format
    }()

    private static func date(_ timestamp: String) -> Date? {
        timestampFormat.date(from: timestamp) ?? ISO8601DateFormatter().date(from: timestamp)
    }

    // MARK: Incremental reading

    private func read(_ url: URL, into state: FileState) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return }
        if end < state.offset {  // Rewritten file: start over.
            state.offset = 0
            state.partial = Data()
        }
        try? handle.seek(toOffset: state.offset)
        // A few megabytes at a time, freeing each line's parsed objects as it goes. Reading a whole
        // transcript at once (tens of MB at launch, screenshots included) and keeping every line's
        // objects until the scan ended pushed memory past 350 MB.
        while true {
            let chunk: Data? = autoreleasepool { try? handle.read(upToCount: Self.chunkSize) }
            guard let data = chunk, !data.isEmpty else { break }
            state.offset += UInt64(data.count)

            var buffer = state.partial
            buffer.append(data)
            var lineStart = buffer.startIndex
            while let newline = buffer[lineStart...].firstIndex(of: 0x0A) {
                autoreleasepool { process(buffer[lineStart..<newline], state: state) }
                lineStart = buffer.index(after: newline)
            }
            state.partial = Data(buffer[lineStart...])
        }
    }

    private static let chunkSize = 4 << 20

    private static let userMarker = Data("\"type\":\"user\"".utf8)
    private static let assistantMarker = Data("\"type\":\"assistant\"".utf8)
    private static let titleMarker = Data("\"type\":\"ai-title\"".utf8)

    private func process(_ line: Data.SubSequence, state: FileState) {
        let isTitle = line.range(of: Self.titleMarker) != nil
        guard isTitle || line.range(of: Self.userMarker) != nil || line.range(of: Self.assistantMarker) != nil,
              let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
              let type = object["type"] as? String else { return }

        if type == "ai-title" {
            state.title = object["aiTitle"] as? String
            return
        }
        guard type == "user" || type == "assistant",
              object["isSidechain"] as? Bool != true, object["isMeta"] as? Bool != true else { return }

        state.sawEntry = true
        if let timestamp = object["timestamp"] as? String { state.lastEntry = timestamp }
        if let cwd = object["cwd"] as? String { state.cwd = cwd }
        let message = object["message"] as? [String: Any] ?? [:]
        let blocks = message["content"] as? [[String: Any]] ?? []

        if type == "assistant" {
            if let model = message["model"] as? String, !model.hasPrefix("<") { state.model = model }
            let tools = blocks.filter { $0["type"] as? String == "tool_use" }
            for tool in tools {
                state.steps += 1
                let input = tool["input"] as? [String: Any] ?? [:]
                if AgentPhase.forTool(tool["name"] as? String ?? "") == .editing,
                   let path = (input["file_path"] ?? input["notebook_path"]) as? String {
                    state.editedFiles.insert(path)
                }
            }
            if let tool = tools.last {
                let name = tool["name"] as? String ?? "Tool"
                state.phase = AgentPhase.forTool(name)
                state.action = Self.describe(tool: name, input: tool["input"] as? [String: Any] ?? [:])
            } else if blocks.contains(where: { $0["type"] as? String == "text" })
                        || message["stop_reason"] as? String == "end_turn" {
                state.phase = .done
                state.action = "Waiting for you"
            } else {
                state.phase = .thinking
                state.action = "Thinking…"
            }
        } else {
            // A prompt or a tool result: the model is working on its next step.
            let text = (message["content"] as? String)
                ?? blocks.compactMap { $0["text"] as? String }.joined(separator: " ")
            if text.contains("[Request interrupted") {
                state.phase = .done
                state.action = "Interrupted"
            } else {
                state.phase = .thinking
                state.action = blocks.contains(where: { $0["type"] as? String == "tool_result" })
                    ? "Thinking…" : "Reading your prompt…"
            }
        }
    }

    private static func describe(tool name: String, input: [String: Any]) -> String {
        func file(_ key: String) -> String {
            ((input[key] as? String).map { ($0 as NSString).lastPathComponent }) ?? ""
        }
        switch name {
        case "Bash":
            let command = (input["command"] as? String ?? "").split(separator: "\n").first.map(String.init) ?? ""
            return "$ " + command
        case "Read": return "Reading " + file("file_path")
        case "Edit", "MultiEdit": return "Editing " + file("file_path")
        case "Write": return "Writing " + file("file_path")
        case "NotebookEdit": return "Editing " + file("notebook_path")
        case "Grep", "Glob": return "Searching " + (input["pattern"] as? String ?? "")
        case "WebFetch": return "Reading the web"
        case "WebSearch": return "Searching the web"
        case "Task", "Agent": return "Running a subagent"
        case "TodoWrite": return "Planning"
        default: return name
        }
    }
}

extension AgentSession {
    /// "claude-opus-5-5" → "Opus 5.5".
    var modelDisplayName: String? {
        guard let model else { return nil }
        let parts = model.replacingOccurrences(of: "claude-", with: "").split(separator: "-")
        guard let family = parts.first else { return model }
        let version = parts.dropFirst().prefix(while: { $0.allSatisfy(\.isNumber) && $0.count <= 2 }).joined(separator: ".")
        return family.capitalized + (version.isEmpty ? "" : " " + version)
    }
}

/// Running Claude Code processes, by the project folder their transcripts go to.
enum ClaudeProcesses {
    /// Project folder names (as under ~/.claude/projects) of every running `claude` process.
    static func projectFolders() -> Set<String> {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(capacity) + 64)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0 else { return [] }
        var folders = Set<String>()
        var name = [CChar](repeating: 0, count: 256)
        var path = [CChar](repeating: 0, count: 4096)
        for pid in pids.prefix(Int(count)) where pid > 0 {
            // The native install runs a file named after its version (…/claude/versions/2.1.337), so
            // the process is called "2.1.337": check the path of anything called that or "claude".
            guard proc_name(pid, &name, UInt32(name.count)) > 0 else { continue }
            let short = String(cString: name)
            guard short.lowercased() == "claude" || short.allSatisfy({ $0.isNumber || $0 == "." }),
                  proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { continue }
            let executable = String(cString: path)
            guard executable.hasSuffix("/claude") || executable.contains("/claude/versions/") else { continue }
            var info = proc_vnodepathinfo()
            let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { continue }
            let cwd = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            folders.insert(folderName(for: cwd))
        }
        return folders
    }

    /// Claude Code names a project's folder after its directory, every character other than an
    /// ASCII letter or digit turned into "-": /Users/me/My App → -Users-me-My-App.
    static func folderName(for path: String) -> String {
        String(path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }
}
