import Foundation

/// Codex's plan limits, from the newest `token_count` event in its session files.
struct CodexLimits: Equatable {
    struct Window: Equatable {
        var usedPercent: Double
        var resetsAt: Date?
    }
    var fiveHour: Window?
    var week: Window?
}

/// Live Codex activity (the CLI and Codex Desktop), read from the session files in
/// `~/.codex/sessions/<year>/<month>/<day>/rollout-*.jsonl`.
///
/// Read-only, like Claude Code's: a session is listed while its file changed in the last 20
/// minutes, and files are read incrementally. Most lines are tool output, token counts and
/// encrypted reasoning, so each line is checked for the few event types used before any parsing.
final class CodexScanner: @unchecked Sendable {
    private final class FileState {
        var offset: UInt64 = 0
        var partial = Data()
        var size = 0
        var modified = Date.distantPast
        var id: String?
        var title: String?
        var cwd: String?
        var model: String?
        var phase: AgentPhase = .idle
        var action = ""
        var steps = 0
        var editedFiles = Set<String>()
        var sawTask = false
        var taskOpen = false
        var lastEvent: Date?
        /// Codex's own reviewer threads (model "codex-auto-review"), not the user's sessions.
        var isInternal = false
    }

    static var root: String { NSHomeDirectory() + "/.codex/sessions" }

    private var states: [String: FileState] = [:]
    private let window: TimeInterval

    /// `window`: how long after its last change a session is listed (20 minutes; tests widen it).
    init(window: TimeInterval = 20 * 60) { self.window = window }
    private var limits: CodexLimits?
    private var limitsDate = Date.distantPast
    private var limitsChecked: (path: String, size: Int)?

    func scan() -> (sessions: [AgentSession], limits: CodexLimits?) {
        let now = Date()
        let files = Self.sessionFiles()
        let recent = files.filter { now.timeIntervalSince($0.modified) < window }
        let running = CodexProcesses.anyRunning()
        var sessions: [AgentSession] = []
        var live = Set<String>()
        for file in recent {
            live.insert(file.path)
            let state = states[file.path] ?? FileState()
            states[file.path] = state
            if state.size != file.size || state.modified != file.modified {
                read(URL(fileURLWithPath: file.path), into: state)
                state.size = file.size
                state.modified = file.modified
            }
            guard state.sawTask || state.title != nil, !state.isInternal else { continue }
            sessions.append(session(state, path: file.path, now: now, running: running))
        }
        states = states.filter { live.contains($0.key) }
        // No recent session: the limits still come from the newest files that have them, read from
        // their ends (a session just opened has no token counts yet).
        if limits == nil || recent.isEmpty, let newest = files.max(by: { $0.modified < $1.modified }),
           limitsChecked.map({ $0.path != newest.path || $0.size != newest.size }) ?? true {
            limitsChecked = (newest.path, newest.size)
            for file in files.sorted(by: { $0.modified > $1.modified }).prefix(5) {
                if readLimits(fromEndOf: URL(fileURLWithPath: file.path)) { break }
            }
        }
        let sorted = sessions.sorted { a, b in
            if a.isWorking != b.isWorking { return a.isWorking }
            return a.updated > b.updated
        }
        return (sorted, limits)
    }

    private static func sessionFiles() -> [(path: String, modified: Date, size: Int)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: URL(fileURLWithPath: root, isDirectory: true),
                                                         includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        var files: [(String, Date, Int)] = []
        for case let url as URL in walker where url.pathExtension == "jsonl" && url.lastPathComponent.hasPrefix("rollout-") {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let modified = values.contentModificationDate else { continue }
            files.append((url.path, modified, values.fileSize ?? 0))
        }
        return files
    }

    private func session(_ state: FileState, path: String, now: Date, running: Bool) -> AgentSession {
        let project = state.cwd.map { ($0 as NSString).lastPathComponent } ?? "Codex"
        var phase = state.phase
        var action = state.action
        let quiet = now.timeIntervalSince(state.lastEvent ?? state.modified)
        // Working only while a turn is open, Codex is running, and something happened lately.
        if phase.isWorking, !state.taskOpen || quiet > 10 * 60 || (!running && quiet > 60) {
            phase = .idle
            action = "Idle"
        }
        return AgentSession(id: state.id ?? path, title: state.title ?? project, project: project, model: state.model,
                            phase: phase, action: action, steps: state.steps, filesEdited: state.editedFiles.count,
                            updated: state.modified, provider: .codex)
    }

    // MARK: Incremental reading

    private static let chunkSize = 4 << 20

    private func read(_ url: URL, into state: FileState) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return }
        if end < state.offset {
            state.offset = 0
            state.partial = Data()
        }
        try? handle.seek(toOffset: state.offset)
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

    private static func marker(_ text: String) -> Data { Data(text.utf8) }
    private static let meta = marker("\"type\":\"session_meta\""), context = marker("\"type\":\"turn_context\"")
    private static let settings = marker("\"thread_settings_applied\""), started = marker("\"type\":\"task_started\"")
    private static let complete = marker("\"type\":\"task_complete\""), aborted = marker("\"type\":\"turn_aborted\"")
    private static let reasoning = marker("\"type\":\"reasoning\""), customTool = marker("\"type\":\"custom_tool_call\"")
    private static let function = marker("\"type\":\"function_call\""), message = marker("\"type\":\"message\"")
    private static let userRole = marker("\"role\":\"user\""), tokenCount = marker("\"type\":\"token_count\"")
    private static let rateLimits = marker("\"rate_limits\"")

    private func process(_ line: Data.SubSequence, state: FileState) {
        func has(_ marker: Data) -> Bool { line.range(of: marker) != nil }
        // Encrypted reasoning is long and needs no parsing: Codex is thinking.
        if has(Self.reasoning), !has(Self.customTool), !has(Self.function) {
            if state.taskOpen { state.phase = .thinking; state.action = "Thinking…" }
            return
        }
        let wanted = has(Self.meta) || has(Self.context) || has(Self.settings) || has(Self.started) || has(Self.complete)
            || has(Self.aborted) || has(Self.customTool) || has(Self.function) || (has(Self.message) && has(Self.userRole))
            || (has(Self.tokenCount) && has(Self.rateLimits))
        guard wanted, let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { return }
        let payload = object["payload"] as? [String: Any] ?? [:]
        let timestamp = (object["timestamp"] as? String).flatMap(Self.date)
        let type = object["type"] as? String ?? ""
        let kind = payload["type"] as? String ?? ""

        switch (type, kind) {
        case ("session_meta", _):
            state.id = payload["id"] as? String ?? payload["session_id"] as? String
            state.cwd = payload["cwd"] as? String ?? state.cwd
        case ("turn_context", _):
            state.cwd = payload["cwd"] as? String ?? state.cwd
            if let model = payload["model"] as? String { setModel(model, state) }
        case (_, "thread_settings_applied"):
            if let model = (payload["thread_settings"] as? [String: Any])?["model"] as? String { setModel(model, state) }
        case (_, "task_started"):
            state.sawTask = true
            state.taskOpen = true
            state.phase = .thinking
            state.action = "Thinking…"
            state.lastEvent = timestamp ?? state.lastEvent
        case (_, "task_complete"):
            state.taskOpen = false
            state.phase = .done
            state.action = "Waiting for you"
            state.lastEvent = timestamp ?? state.lastEvent
        case (_, "turn_aborted"):
            state.taskOpen = false
            state.phase = .done
            state.action = "Interrupted"
            state.lastEvent = timestamp ?? state.lastEvent
        case (_, "custom_tool_call"), (_, "function_call"):
            state.steps += 1
            state.lastEvent = timestamp ?? state.lastEvent
            let name = payload["name"] as? String ?? "tool"
            let input = payload["input"] as? String ?? payload["arguments"] as? String ?? ""
            (state.phase, state.action) = Self.describe(tool: name, input: input, edited: &state.editedFiles)
        case (_, "message"):
            guard state.title == nil else { break }
            // The first thing the user wrote, not what Codex adds around it (environment and file
            // context, review histories) or a bare "continue".
            let texts = (payload["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
            for text in texts {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                let first = trimmed.split(separator: "\n").first.map(String.init) ?? trimmed
                guard !first.hasPrefix("<"), !first.hasPrefix("#"), !first.hasPrefix("The following is the Codex agent history"),
                      first.count >= 12 else { continue }
                state.title = String(first.prefix(60))
                break
            }
        case (_, "token_count"):
            if let limits = Self.limits(from: payload), (timestamp ?? .distantPast) >= limitsDate {
                self.limits = limits
                limitsDate = timestamp ?? Date()
            }
        default:
            break
        }
    }

    private func setModel(_ model: String, _ state: FileState) {
        state.model = model
        if model.contains("auto-review") { state.isInternal = true }
    }

    /// What a tool call means, for the notch: Codex runs code cells and shell commands, applies
    /// patches, and waits or messages you.
    private static func describe(tool name: String, input: String, edited: inout Set<String>) -> (AgentPhase, String) {
        if name.contains("patch") || input.contains("*** Begin Patch") {
            let files = input.split(separator: "\n").compactMap { line -> String? in
                for prefix in ["*** Update File: ", "*** Add File: ", "*** Delete File: "] where line.hasPrefix(prefix) {
                    return String(line.dropFirst(prefix.count))
                }
                return nil
            }
            edited.formUnion(files)
            return (.editing, "Editing " + (files.first.map { ($0 as NSString).lastPathComponent } ?? "files"))
        }
        switch name {
        case "wait", "sleep": return (.running, "Waiting for a command…")
        case "send_message_to_user_async": return (.thinking, "Writing to you")
        case "request_user_input_async": return (.done, "Waiting for your answer")
        case "web_search", "search": return (.searching, "Searching the web")
        default:
            // A shell command ({"cmd": [...]} or {"command": ...}) or a code cell: its first line.
            var command = input
            if let json = (try? JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any] {
                if let parts = (json["cmd"] ?? json["command"]) as? [String] { command = parts.joined(separator: " ") }
                else if let text = (json["cmd"] ?? json["command"]) as? String { command = text }
            }
            let line = command.split(separator: "\n").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? name
            return (.running, "$ " + String(line.prefix(80)))
        }
    }

    private static func limits(from payload: [String: Any]) -> CodexLimits? {
        guard let rates = payload["rate_limits"] as? [String: Any] else { return nil }
        func window(_ key: String) -> CodexLimits.Window? {
            guard let value = rates[key] as? [String: Any], let used = (value["used_percent"] as? NSNumber)?.doubleValue else { return nil }
            let reset = (value["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            return CodexLimits.Window(usedPercent: used, resetsAt: reset)
        }
        let result = CodexLimits(fiveHour: window("primary"), week: window("secondary"))
        return result.fiveHour == nil && result.week == nil ? nil : result
    }

    /// The newest limits in the last half megabyte of a file; false when there are none.
    @discardableResult
    private func readLimits(fromEndOf url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url), let end = try? handle.seekToEnd() else { return false }
        defer { try? handle.close() }
        try? handle.seek(toOffset: end > 512 << 10 ? end - (512 << 10) : 0)
        guard let data = try? handle.readToEnd() else { return false }
        for line in data.split(separator: 0x0A).reversed() where line.range(of: Self.rateLimits) != nil && line.range(of: Self.tokenCount) != nil {
            if let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
               let found = Self.limits(from: object["payload"] as? [String: Any] ?? [:]) {
                limits = found
                limitsDate = (object["timestamp"] as? String).flatMap(Self.date) ?? Date()
                return true
            }
        }
        return false
    }

    private static let timestampFormat: ISO8601DateFormatter = {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format
    }()

    private static func date(_ timestamp: String) -> Date? {
        timestampFormat.date(from: timestamp) ?? ISO8601DateFormatter().date(from: timestamp)
    }
}

/// Whether Codex (the CLI or Codex Desktop) is running at all.
enum CodexProcesses {
    static func anyRunning() -> Bool {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return false }
        var pids = [pid_t](repeating: 0, count: Int(capacity) + 64)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        var name = [CChar](repeating: 0, count: 256)
        for pid in pids.prefix(Int(max(0, count))) where pid > 0 {
            guard proc_name(pid, &name, UInt32(name.count)) > 0 else { continue }
            if String(cString: name).lowercased().contains("codex") { return true }
        }
        return false
    }
}

extension AgentSession {
    /// "gpt-6.3-astra" → "GPT-6.3 Astra".
    var codexModelDisplayName: String? {
        guard let model else { return nil }
        var parts = model.split(separator: "-").map(String.init)
        guard let first = parts.first else { return model }
        var name = first.lowercased() == "gpt" ? "GPT" : first.capitalized
        parts.removeFirst()
        if let version = parts.first, version.first?.isNumber == true { name += "-" + version; parts.removeFirst() }
        return ([name] + parts.map(\.capitalized)).joined(separator: " ")
    }
}
