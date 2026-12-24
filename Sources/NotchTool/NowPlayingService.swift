import AppKit
import SwiftUI

struct NowPlayingInfo: Equatable {
    var title = ""
    var artist = ""
    var album = ""
    var bundleID: String?
    /// Seconds.
    var duration: Double = 0
    /// Elapsed seconds at `timestamp`.
    var elapsed: Double = 0
    var timestamp = Date()
    var rate: Double = 1
    var playing = false

    var hasContent: Bool { !title.isEmpty }
    /// A notification sound (WhatsApp's ping is 2 seconds): a player to macOS, but not music to anyone.
    var isSoundEffect: Bool { duration > 0 && duration < 10 }

    func elapsed(at date: Date) -> Double {
        var value = elapsed
        if playing { value += date.timeIntervalSince(timestamp) * (rate > 0 ? rate : 1) }
        if duration > 0 { value = min(value, duration) }
        return max(0, value)
    }
}

/// Now-playing information for whatever app is playing (Music, Spotify, browsers, ...).
///
/// Several apps can play at once. macOS has one *current* player, the last that started playing, and
/// only that one takes commands from macToys, even after it's paused. The others can be shown and
/// silenced. `info` and the rest describe the player on show, which a swipe changes.
///
/// MediaRemote is restricted for third-party apps on recent macOS, so this uses the bundled
/// MediaRemoteAdapter (loaded by the system `perl`) and streams its JSON output.
@MainActor
final class NowPlayingService: ObservableObject {
    @Published private(set) var info = NowPlayingInfo()
    /// Every app with something to play, in a stable order.
    @Published private(set) var players: [MediaPlayer] = []
    /// The player on show (nil until the list of players is known).
    @Published private(set) var shownPID: Int?
    /// The player on show is the current one, so play, skip and seek reach it.
    @Published private(set) var canControl = true
    let silencer = AppSilencer()
    @Published private(set) var artwork: NSImage?
    @Published private(set) var artworkColor: NSColor?
    @Published private(set) var sourceIcon: NSImage?
    @Published private(set) var sourceName: String?
    enum SkipDirection { case forward, backward }
    /// True from a next/previous click until the player reports the new track (or a timeout).
    @Published private(set) var isSkipping = false
    /// Direction of the latest next/previous click, for the title transition.
    @Published private(set) var lastSkip = SkipDirection.forward
    /// Playing, but nothing can be heard: the player's sound is muted (a muted browser tab keeps
    /// reporting "playing") or the Mac's output is muted.
    @Published private(set) var isMuted = false
    /// True while something plays, and for a short grace period after it pauses.
    @Published private(set) var isActive = false
    @Published private(set) var available = true

    private let perl = URL(fileURLWithPath: "/usr/bin/perl")
    private let scriptURL: URL?
    private let frameworkURL: URL?
    private let seekHelperURL: URL?
    /// What the current player reports, whether or not it's on show.
    private struct Current {
        var info = NowPlayingInfo()
        var artwork: NSImage?
        var artworkColor: NSColor?
    }
    private var current = Current()
    private var currentPID: Int?
    /// macOS's current player is only a notification sound, which isn't shown.
    private var currentIsEffect = false
    /// The last current player that wasn't a notification sound: the controls go back to it.
    private var lastRealPID: Int?
    private var electing = false
    private var lastElect: (pid: Int, at: Date)?
    private let stream = PlayersStream()
    /// The player kept on show: the one swiped to, or the one that was showing when the notch opened.
    private var pick: Int?
    private var pickedBySwipe = false
    private var isOpen = false
    /// Shown while closed when the current player is paused and this one is playing.
    private var audiblePID: Int?
    private var settleTask: Task<Void, Never>?
    private var pausedSince: [Int: Date] = [:]
    private var process: Process?
    private let parser = AdapterParser()
    private let queue = DispatchQueue(label: "GlassNotch.NowPlaying")
    private var idleTask: Task<Void, Never>?
    private var skipTimeout: Task<Void, Never>?
    private var muteTimer: Timer?
    private var lastPreviousPress: Date?
    /// Asking the adapter for the full state while a playing track's length is unknown.
    private var durationFetch: Task<Void, Never>?
    private var durationFetchTrack: String?
    /// Tracks already paused and resumed once to make the player publish its position.
    private var nudgedTracks: Set<String> = []
    private var lastUserToggle: Date?
    private var silentChecks = 0
    /// Apps heard producing sound this session; others are not judged muted (see AudioOutputProbe).
    private var heardApps: Set<String> = []
    private var restartDelay: TimeInterval = 1
    private var stopped = false

    init() {
        scriptURL = Bundle.main.resourceURL?.appendingPathComponent("mediaremote-adapter.pl")
        frameworkURL = Bundle.main.privateFrameworksURL?.appendingPathComponent("MediaRemoteAdapter.framework")
        seekHelperURL = Bundle.main.privateFrameworksURL?.appendingPathComponent("MediaRemoteSeek.dylib")
    }

    func start() {
        stopped = false
        guard let script = scriptURL, let framework = frameworkURL,
              FileManager.default.fileExists(atPath: script.path),
              FileManager.default.fileExists(atPath: framework.path) else {
            available = false
            return
        }
        launch(script: script, framework: framework)
        stream.onChange = { [weak self] players, current in self?.playersChanged(players, current: current) }
        stream.start()
    }

    func stop() {
        stopped = true
        stream.stop()
        silencer.restoreAll()
        settleTask?.cancel()
        durationFetch?.cancel()
        durationFetch = nil
        process?.terminate()
        process = nil
    }

    private func launch(script: URL, framework: URL) {
        let process = Process()
        process.executableURL = perl
        process.arguments = [script.path, framework.path, "stream", "--micros", "--debounce=80"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        let parser = self.parser
        let queue = self.queue
        queue.async { parser.reset() }

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            queue.async {
                guard let update = parser.feed(data) else { return }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.apply(update) }
                }
            }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.processEnded() }
            }
        }

        do {
            try process.run()
            self.process = process
            available = true
        } catch {
            available = false
        }
    }

    private func processEnded() {
        process = nil
        guard !stopped, let script = scriptURL, let framework = frameworkURL else { return }
        let delay = restartDelay
        restartDelay = min(restartDelay * 2, 30)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !self.stopped, self.process == nil else { return }
            self.launch(script: script, framework: framework)
        }
    }

    private func apply(_ update: AdapterUpdate) {
        restartDelay = 1
        var next = update.info
        let last = current.info
        // Some players (Firefox) publish updates without the duration or position while playing.
        // Keep the last known values for the same track instead of hiding or resetting the bar.
        if next.title == last.title && next.artist == last.artist && next.bundleID == last.bundleID {
            if !update.durationKnown { next.duration = last.duration }
            if !update.elapsedKnown {
                let now = Date()
                next.elapsed = last.elapsed(at: now)
                next.timestamp = now
            }
        }
        if next.title != last.title || next.bundleID != last.bundleID { endSkip() }
        current.info = next

        switch update.artwork {
        case .unchanged: break
        case .cleared:
            current.artwork = nil
            current.artworkColor = nil
        case .image(let image, let color):
            current.artwork = image
            current.artworkColor = color
        }
        if !current.info.hasContent {
            current.artwork = nil
            current.artworkColor = nil
        }
        refreshShown()
        fetchDurationIfMissing()
    }

    // MARK: - Several players

    /// The player on show when it isn't the current one.
    private var shownOther: MediaPlayer? {
        guard let shownPID, shownPID != currentPID else { return nil }
        return players.first { $0.pid == shownPID }
    }

    var isSilenced: Bool { shownPID.map(silencer.silenced.contains) ?? false }

    private func playersChanged(_ all: [MediaPlayer], current pid: Int?) {
        // The current player always counts; others need a track to show. Notification sounds never do.
        currentIsEffect = all.first { $0.pid == pid }?.info.isSoundEffect ?? current.info.isSoundEffect
        players = all.filter { !$0.info.isSoundEffect && ($0.info.hasContent || $0.pid == pid) }
        currentPID = pid
        if !currentIsEffect {
            if let pid { lastRealPID = pid }
        } else if let effect = all.first(where: { $0.pid == pid }), !effect.info.playing,
                  let back = players.first(where: { $0.pid == lastRealPID }) ?? players.first(where: { $0.info.playing }) {
            giveControlBack(to: back)
        }
        if let pick, !players.contains(where: { $0.pid == pick }) { releasePick() }
        restoreSoundIfDone()
        refreshShown()
    }

    /// Once a silenced app has stopped for good or quit, it gets its sound back, so playing it again
    /// later isn't mysteriously silent. (Players also stop for a moment between tracks.)
    private func restoreSoundIfDone() {
        for pid in silencer.silenced {
            guard let player = players.first(where: { $0.pid == pid }) else {
                silencer.restore(pid: pid)
                continue
            }
            if player.info.playing {
                pausedSince[pid] = nil
            } else if pausedSince[pid] == nil {
                let start = Date()
                pausedSince[pid] = start
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(3))
                    guard let self, self.pausedSince[pid] == start else { return }
                    self.pausedSince[pid] = nil
                    self.silencer.restore(pid: pid)
                    self.refreshShown()
                }
            }
        }
    }

    private func releasePick() {
        pick = nil
        pickedBySwipe = false
    }

    /// Decides which player to show, and shows it. Open: the one that was showing, or was swiped to.
    /// Closed: a swiped-to player while it can be heard; otherwise the current player, unless it's
    /// paused and another can be heard (a finished video in Safari over music in Firefox).
    private func refreshShown() {
        func audible(_ player: MediaPlayer) -> Bool { player.info.playing && !silencer.silenced.contains(player.pid) }
        if !isOpen, let pick, let player = players.first(where: { $0.pid == pick }), !audible(player) { releasePick() }

        var wanted: Int?
        if !players.contains(where: { $0.pid == currentPID && audible($0) }) {
            wanted = players.first { $0.pid != currentPID && audible($0) }?.pid
        }
        if wanted == nil || wanted == audiblePID {
            settleTask?.cancel()
            settleTask = nil
            audiblePID = wanted
        } else if settleTask == nil {
            // The current player also stops between tracks: wait before moving on.
            settleTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                guard let self, !Task.isCancelled else { return }
                self.settleTask = nil
                self.audiblePID = wanted
                self.refreshShown()
            }
        }
        show(pick ?? audiblePID ?? (currentIsEffect ? players.first?.pid : currentPID))
    }

    private func show(_ pid: Int?) {
        if shownPID != pid {
            shownPID = pid
            notchTrace("players: showing \(players.first { $0.pid == pid }?.appID ?? "the current player") of \(players.map(\.appID))")
        }
        let other = shownOther
        if canControl != (other == nil) { canControl = other == nil }
        let next = other.map { Current(info: $0.info, artwork: $0.artwork, artworkColor: $0.artworkColor) } ?? (currentIsEffect ? Current() : current)
        let sourceChanged = next.info.bundleID != info.bundleID
        if next.info != info { info = next.info }
        if next.artwork !== artwork { artwork = next.artwork }
        if next.artworkColor != artworkColor { artworkColor = next.artworkColor }
        if sourceChanged {
            silentChecks = 0
            if isMuted { isMuted = false }
            updateSource(info.bundleID)
        }
        updateActivity()
    }

    /// Keeps the player on show steady while the notch is open, whatever starts or stops meanwhile.
    func notchOpened() {
        isOpen = true
        if pick == nil { pick = shownPID }
    }

    func notchClosed() {
        isOpen = false
        if !pickedBySwipe { releasePick() }
        refreshShown()
    }

    /// Shows the next or previous player (a two-finger swipe). False when there's only one.
    @discardableResult
    func switchPlayer(_ direction: SkipDirection) -> Bool {
        guard players.count > 1 else { return false }
        let index = players.firstIndex { $0.pid == shownPID } ?? 0
        let step = direction == .forward ? 1 : players.count - 1
        showPlayer(players[(index + step) % players.count].pid, from: direction)
        return true
    }

    func showPlayer(_ pid: Int, from direction: SkipDirection) {
        guard pid != shownPID else { return }
        endSkip()
        lastSkip = direction
        pick = pid
        pickedBySwipe = true
        show(pid)
    }

    /// Cuts the sound of the player on show, or gives it back.
    func toggleSilence() {
        guard let pid = shownPID, let app = info.bundleID else { return }
        if silencer.silenced.contains(pid) {
            silencer.restore(pid: pid)
            objectWillChange.send()
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let done = await self.silencer.silence(pid: pid, appID: app)
            self.objectWillChange.send()
            if !done { self.onSilenceFailed?(self.sourceName ?? "that app") }
        }
    }

    /// Called with the app's name when its sound couldn't be cut.
    var onSilenceFailed: ((String) -> Void)?

    /// Apps silenced now, for the menu.
    var silencedApps: [(pid: Int, name: String)] {
        players.filter { silencer.silenced.contains($0.pid) }.map { ($0.pid, $0.name ?? $0.appID) }
    }

    func restoreSound(pid: Int) {
        silencer.restore(pid: pid)
        refreshShown()
    }

    /// Some players (browsers especially) announce a new track before they know its length, and
    /// send the length again only when playback pauses, so the seek bar stayed empty until then.
    /// While a track's length is unknown, ask the adapter for the full state a few times.
    private func fetchDurationIfMissing() {
        let track = "\(current.info.bundleID ?? "")|\(current.info.title)"
        guard current.info.hasContent, current.info.duration <= 0 else {
            durationFetch?.cancel()
            durationFetch = nil
            durationFetchTrack = nil
            return
        }
        guard durationFetchTrack != track else { return }
        durationFetch?.cancel()
        durationFetchTrack = track
        durationFetch = Task { @MainActor [weak self] in
            // Waits between attempts: about 0.3, 1, 2.5, 5 and 10 seconds after the track appeared.
            for (attempt, wait) in [0.3, 0.7, 1.5, 2.5, 5.0].enumerated() {
                try? await Task.sleep(for: .seconds(wait))
                guard let self, !Task.isCancelled else { return }
                guard let fetched = await self.fetchState(), !Task.isCancelled else { continue }
                // Stop if the track changed meanwhile, or the stream sent the length itself.
                guard "\(self.current.info.bundleID ?? "")|\(self.current.info.title)" == track, self.current.info.duration <= 0 else { return }
                guard fetched.title == self.current.info.title, fetched.duration > 0 else {
                    // Firefox publishes a video's length and position only once its play/pause state
                    // changes, so pause and resume it once, as pausing by hand would.
                    if attempt == 1, Prefs.shared.nudgeFirefox, fetched.playing, fetched.title == self.current.info.title,
                       Self.publishesPositionLate(self.current.info.bundleID), !self.nudgedTracks.contains(track),
                       self.lastUserToggle.map({ Date().timeIntervalSince($0) > 3 }) ?? true {
                        if self.nudgedTracks.count > 200 { self.nudgedTracks.removeAll() }
                        self.nudgedTracks.insert(track)
                        await self.nudgePlayback(title: fetched.title)
                    }
                    continue
                }
                if ProcessInfo.processInfo.environment["GLASSNOTCH_TRACE"] != nil {
                    FileHandle.standardError.write(Data("GlassNotch: length of \"\(fetched.title)\" fetched: \(fetched.duration) s\n".utf8))
                }
                var next = self.current.info
                next.duration = fetched.duration
                next.elapsed = fetched.elapsed
                next.timestamp = fetched.timestamp
                next.rate = fetched.rate
                self.current.info = next
                self.refreshShown()
                return
            }
        }
    }

    /// Gecko browsers (Firefox, Zen, LibreWolf) leave out a video's length and position until its
    /// play/pause state changes.
    private static func publishesPositionLate(_ bundleID: String?) -> Bool {
        guard let id = bundleID?.lowercased() else { return false }
        return id.hasPrefix("org.mozilla.") || id.hasPrefix("app.zen-browser.") || id.contains("librewolf")
    }

    /// Pauses and resumes straight away (about 0.15 s), then makes sure the track plays again.
    private func nudgePlayback(title: String) async {
        if ProcessInfo.processInfo.environment["GLASSNOTCH_TRACE"] != nil {
            FileHandle.standardError.write(Data("GlassNotch: pausing and resuming \"\(title)\" so the player publishes its length\n".utf8))
        }
        await runAndWait("send", "1")   // kMRAPause
        try? await Task.sleep(for: .milliseconds(150))
        await runAndWait("send", "0")   // kMRAPlay
        try? await Task.sleep(for: .milliseconds(800))
        if let state = await fetchState(), state.title == title, !state.playing {
            await runAndWait("send", "0")
        }
    }

    /// Like `run`, but returns once the adapter has sent the command.
    private func runAndWait(_ args: String...) async {
        guard let script = scriptURL, let framework = frameworkURL else { return }
        let perl = self.perl
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = perl
                process.arguments = [script.path, framework.path] + args
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                if (try? process.run()) != nil { process.waitUntilExit() }
                continuation.resume()
            }
        }
    }

    /// The adapter's full now-playing state, read once ("get").
    private func fetchState() async -> NowPlayingInfo? {
        guard let script = scriptURL, let framework = frameworkURL else { return nil }
        let perl = self.perl
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = perl
                process.arguments = [script.path, framework.path, "get", "--micros"]
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                do { try process.run() } catch {
                    continuation.resume(returning: nil)
                    return
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard let state = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: AdapterParser.info(from: state))
            }
        }
    }

    private func updateSource(_ bundleID: String?) {
        guard let bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            sourceIcon = nil
            sourceName = nil
            return
        }
        sourceIcon = NSWorkspace.shared.icon(forFile: url.path)
        let bundle = Bundle(url: url)
        sourceName = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
    }

    private func updateActivity() {
        updateMuteMonitoring()
        if info.hasContent && info.playing {
            idleTask?.cancel()
            idleTask = nil
            if !isActive { isActive = true }
        } else if !info.hasContent {
            idleTask?.cancel()
            idleTask = nil
            if isActive { isActive = false }
        } else if isActive && idleTask == nil {
            idleTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(8))
                guard let self, !Task.isCancelled else { return }
                self.idleTask = nil
                if !self.info.playing { self.isActive = false }
            }
        }
    }

    // MARK: - Muted playback

    /// Checks once a second while something plays.
    private func updateMuteMonitoring() {
        if info.hasContent && info.playing {
            guard muteTimer == nil else { return }
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkMuted() }
            }
            RunLoop.main.add(timer, forMode: .common)
            muteTimer = timer
        } else {
            muteTimer?.invalidate()
            muteTimer = nil
            silentChecks = 0
            if isMuted { isMuted = false }
        }
    }

    private func checkMuted() {
        guard info.hasContent, info.playing, let app = info.bundleID else { return }
        let outputting = AudioOutputProbe.isOutputting(appBundleID: app)
        if outputting == true { heardApps.insert(app) }
        let trusted = AudioOutputProbe.isWellKnown(app) || heardApps.contains(app)
        let silent = AudioOutputProbe.isSystemOutputMuted() || (outputting == false && trusted)
        // Sound starts a moment after "playing" and drops out while buffering: wait for two checks.
        silentChecks = silent ? silentChecks + 1 : 0
        let muted = silentChecks >= 2
        if muted != isMuted { isMuted = muted }
    }

    // MARK: - Commands

    // These reach the current player only; the views offer them only when it's on show.

    func togglePlayPause() {
        guard canControl else { return }
        let now = Date()
        lastUserToggle = now
        current.info.elapsed = current.info.elapsed(at: now)
        current.info.timestamp = now
        current.info.playing.toggle()
        info = current.info
        updateActivity()
        run("send", "2")
    }

    func nextTrack() {
        guard canControl else { return }
        beginSkip(.forward)
        run("send", "4")
    }

    /// Like a CD player: the first press goes back to the start of the track; a second press soon
    /// after (or a press within the first seconds) goes to the previous track.
    func previousTrack() {
        guard canControl else { return }
        let now = Date()
        let pressedAgain = lastPreviousPress.map { now.timeIntervalSince($0) < 3 } ?? false
        let nearStart = info.duration > 0 && info.elapsed(at: now) < 3
        if pressedAgain || nearStart {
            lastPreviousPress = nil
            beginSkip(.backward)
            run("send", "5")
        } else {
            lastPreviousPress = now
            seek(to: 0)
        }
    }

    /// Jumps back or ahead by `seconds` (the ⟲15 and 15⟳ buttons). Without a known position (Firefox
    /// reports none until its playback state changes), a jump from our guess would land anywhere, so
    /// the player's own skip back/ahead command is sent instead (kMRASkipBackward/Forward).
    func skip(by seconds: Double) {
        guard canControl, info.hasContent else { return }
        if info.duration > 0 {
            seek(to: info.elapsed(at: Date()) + seconds)
        } else {
            run("send", seconds < 0 ? "18" : "17")
        }
    }

    private func beginSkip(_ direction: SkipDirection) {
        lastSkip = direction
        isSkipping = true
        skipTimeout?.cancel()
        // "Previous" may just restart the track, so the title never changes: undo the dimming.
        skipTimeout = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            self.endSkip()
        }
    }

    private func endSkip() {
        skipTimeout?.cancel()
        skipTimeout = nil
        if isSkipping { isSkipping = false }
    }

    func seek(to seconds: Double) {
        guard canControl else { return }
        let seconds = max(0, info.duration > 0 ? min(seconds, info.duration) : seconds)
        current.info.elapsed = seconds
        current.info.timestamp = Date()
        info = current.info
        guard let helper = seekHelperURL, FileManager.default.fileExists(atPath: helper.path) else {
            run("seek", String(Int64(seconds * 1_000_000)))
            return
        }
        // Sends "seek to playback position" directly; falls back to the adapter if it is rejected.
        let process = Process()
        process.executableURL = perl
        process.arguments = ["-e", Self.seekLoader, helper.path]
        process.environment = ["GLASSNOTCH_SEEK_SECONDS": String(format: "%.3f", seconds)]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] process in
            guard process.terminationStatus != 0 else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.run("seek", String(Int64(seconds * 1_000_000))) }
            }
        }
        do { try process.run() } catch { run("seek", String(Int64(seconds * 1_000_000))) }
    }

    /// A notification sound stays macOS's current player after it ends (WhatsApp's ping does), so
    /// play, pause and seek, the notch's and the keyboard's, would go to it instead of the music.
    /// This makes the music current again (see glassnotch_elect in Helpers/MediaRemoteSeek.m).
    private func giveControlBack(to player: MediaPlayer) {
        guard !electing, lastElect.map({ $0.pid != player.pid || Date().timeIntervalSince($0.at) > 5 }) ?? true,
              let helper = seekHelperURL, FileManager.default.fileExists(atPath: helper.path) else { return }
        electing = true
        lastElect = (player.pid, Date())
        let ids = [player.appID, player.client].reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let perl = self.perl, loader = Self.electLoader, pid = player.pid, name = player.appID
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            func step(_ name: String, _ app: String) -> Bool {
                let process = Process()
                process.executableURL = perl
                process.arguments = ["-e", loader, helper.path]
                process.environment = ["GLASSNOTCH_ELECT_STEP": name, "GLASSNOTCH_ELECT_APP": app, "GLASSNOTCH_ELECT_PID": String(pid)]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return false }
                process.waitUntilExit()
                return process.terminationStatus == 0
            }
            // Override in one process, clear in the next (see the helper), whatever the first did.
            var elected = false
            for id in ids where !elected {
                _ = step("set", id)
                elected = step("clear", id)
            }
            let done = elected
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.electing = false
                    notchTrace("players: controls back to \(name) after a notification sound: \(done ? "done" : "failed")")
                }
            }
        }
    }

    private static let electLoader = """
        use DynaLoader;
        my $h = DynaLoader::dl_load_file($ARGV[0], 0) or exit 2;
        my $s = DynaLoader::dl_find_symbol($h, "glassnotch_elect") or exit 2;
        DynaLoader::dl_install_xsub("main::glassnotch_elect", $s);
        main::glassnotch_elect();
        exit 1;
        """

    /// Loads the seek helper into the system perl and calls it (see Helpers/MediaRemoteSeek.m).
    private static let seekLoader = """
        use DynaLoader;
        my $h = DynaLoader::dl_load_file($ARGV[0], 0) or exit 2;
        my $s = DynaLoader::dl_find_symbol($h, "glassnotch_seek") or exit 2;
        DynaLoader::dl_install_xsub("main::glassnotch_seek", $s);
        main::glassnotch_seek();
        exit 1;
        """

    func openSourceApp() {
        guard let id = info.bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func run(_ args: String...) {
        guard let script = scriptURL, let framework = frameworkURL else { return }
        let process = Process()
        process.executableURL = perl
        process.arguments = [script.path, framework.path] + args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
}

// MARK: - Stream parsing (runs on a background queue)

enum ArtworkUpdate {
    case unchanged
    case cleared
    case image(NSImage, NSColor?)
}

struct AdapterUpdate {
    var info: NowPlayingInfo
    var artwork: ArtworkUpdate
    /// Whether the player included these in its latest state (absent keys read as 0).
    var durationKnown = true
    var elapsedKnown = true
}

/// Splits the adapter's JSON-lines output, merges diffs into a full state and decodes artwork.
final class AdapterParser: @unchecked Sendable {
    private static let dropDuration = ProcessInfo.processInfo.environment["GLASSNOTCH_DROP_DURATION"] != nil
    private var buffer = Data()
    private var state: [String: Any] = [:]

    func reset() {
        buffer.removeAll()
        state.removeAll()
    }

    func feed(_ chunk: Data) -> AdapterUpdate? {
        // Artwork makes a line of up to megabytes that arrives in small chunks: look for its end in
        // the new chunk only, not through everything received so far each time.
        let complete = chunk.contains(0x0A)
        buffer.append(chunk)
        guard complete else { return nil }
        var changed = false
        var artworkChanged = false

        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<newline)
            buffer.removeSubrange(buffer.startIndex...newline)
            guard !line.isEmpty,
                  let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  object["type"] as? String == "data",
                  let payload = object["payload"] as? [String: Any] else { continue }

            if object["diff"] as? Bool == true {
                for (key, value) in payload {
                    if value is NSNull { state.removeValue(forKey: key) } else { state[key] = value }
                }
                if payload["artworkData"] != nil { artworkChanged = true }
            } else {
                state = payload
                artworkChanged = true
            }
            changed = true
        }
        guard changed else { return nil }
        // Debug aid (`GLASSNOTCH_DROP_DURATION=1`): act like a player that never streams the
        // track's length, to test fetching it.
        if Self.dropDuration { state.removeValue(forKey: "durationMicros") }

        var update = AdapterUpdate(info: makeInfo(), artwork: .unchanged,
                                   durationKnown: state["durationMicros"] is NSNumber,
                                   elapsedKnown: state["elapsedTimeMicros"] is NSNumber)
        if artworkChanged {
            if let base64 = state["artworkData"] as? String,
               let data = Data(base64Encoded: base64),
               let image = NSImage(data: data) {
                update.artwork = .image(image, ArtworkColor.prominent(in: image))
            } else {
                update.artwork = .cleared
            }
        }
        return update
    }

    private func makeInfo() -> NowPlayingInfo {
        Self.info(from: state)
    }

    /// Decodes the adapter's state (a streamed state, or the output of "get").
    static func info(from state: [String: Any]) -> NowPlayingInfo {
        func number(_ key: String) -> Double? { (state[key] as? NSNumber)?.doubleValue }
        var info = NowPlayingInfo()
        info.title = state["title"] as? String ?? ""
        info.artist = state["artist"] as? String ?? ""
        info.album = state["album"] as? String ?? ""
        info.bundleID = state["bundleIdentifier"] as? String
        info.duration = (number("durationMicros") ?? 0) / 1_000_000
        info.elapsed = (number("elapsedTimeMicros") ?? 0) / 1_000_000
        if let micros = number("timestampEpochMicros") {
            info.timestamp = Date(timeIntervalSince1970: micros / 1_000_000)
        }
        info.rate = number("playbackRate") ?? 1
        info.playing = state["playing"] as? Bool ?? false
        return info
    }
}

enum ArtworkColor {
    /// A vivid average color of the artwork, used to tint the glass.
    static func prominent(in image: NSImage) -> NSColor? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let raw = context.data else { return nil }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: 8, height: 8))
        let pixels = raw.assumingMemoryBound(to: UInt8.self)
        var r = 0.0, g = 0.0, b = 0.0
        for i in 0..<64 {
            r += Double(pixels[i * 4])
            g += Double(pixels[i * 4 + 1])
            b += Double(pixels[i * 4 + 2])
        }
        let average = NSColor(srgbRed: r / 64 / 255, green: g / 64 / 255, blue: b / 64 / 255, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return NSColor(hue: hue,
                       saturation: min(1, saturation * 1.4),
                       brightness: min(0.95, max(0.55, brightness * 1.2)),
                       alpha: 1)
    }
}
