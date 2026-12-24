import AppKit

/// One app with something to play, current or not.
struct MediaPlayer: Identifiable {
    let pid: Int
    /// The app people know (Safari, not the WebKit process that plays for it).
    var appID: String
    /// The process's own app, which for a browser's media is WebKit rather than Safari.
    var client: String
    var name: String?
    var info: NowPlayingInfo
    var artwork: NSImage?
    var artworkColor: NSColor?

    var id: Int { pid }
}

/// Every now-playing app, from Helpers/MediaRemotePlayers.m running in the system `perl`.
/// MediaRemoteAdapter only follows the current player, the last one that started playing.
@MainActor
final class PlayersStream {
    /// All players in a stable order (first seen first), and the current one's process.
    var onChange: (([MediaPlayer], Int?) -> Void)?

    private let helper = Bundle.main.privateFrameworksURL?.appendingPathComponent("MediaRemotePlayers.dylib")
    private let queue = DispatchQueue(label: "GlassNotch.Players")
    private var process: Process?
    private var stopped = true
    private var restartDelay: TimeInterval = 1
    private var order: [Int] = []

    func start() {
        guard stopped, let helper, FileManager.default.fileExists(atPath: helper.path) else { return }
        stopped = false
        launch(helper)
    }

    func stop() {
        stopped = true
        process?.terminate()
        process = nil
    }

    private func launch(_ helper: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-e", Self.loader, helper.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let parser = PlayersParser()
        let queue = self.queue
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            queue.async {
                guard let update = parser.feed(data) else { return }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.apply(update.players, current: update.current) }
                }
            }
        }
        process.terminationHandler = { [weak self] process in
            let unsupported = process.terminationStatus == 2
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.ended(unsupported: unsupported) }
            }
        }
        if (try? process.run()) != nil { self.process = process }
    }

    private func ended(unsupported: Bool) {
        process = nil
        guard !stopped else { return }
        order = []
        onChange?([], nil)
        // Status 2: this macOS lacks what the helper needs. The notch then follows the current player.
        guard !unsupported, let helper else { return }
        let delay = restartDelay
        restartDelay = min(restartDelay * 2, 30)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !self.stopped, self.process == nil else { return }
            self.launch(helper)
        }
    }

    private func apply(_ players: [MediaPlayer], current: Int?) {
        restartDelay = 1
        // macOS lists players in a changing order; swiping needs one that stays put.
        order.removeAll { pid in !players.contains { $0.pid == pid } }
        order += players.map(\.pid).filter { !order.contains($0) }
        onChange?(order.compactMap { pid in players.first { $0.pid == pid } }, current)
    }

    private static let loader = """
        use DynaLoader;
        my $h = DynaLoader::dl_load_file($ARGV[0], 0) or exit 2;
        my $s = DynaLoader::dl_find_symbol($h, "glassnotch_players") or exit 2;
        DynaLoader::dl_install_xsub("main::glassnotch_players", $s);
        main::glassnotch_players();
        """
}

/// Splits the helper's JSON lines and keeps each player's artwork between them (it's sent only when
/// it changes). Used on one background queue.
private final class PlayersParser: @unchecked Sendable {
    private var buffer = Data()
    private var artwork: [Int: (image: NSImage, color: NSColor?)] = [:]

    func feed(_ chunk: Data) -> (players: [MediaPlayer], current: Int?)? {
        let complete = chunk.contains(0x0A)
        buffer.append(chunk)
        guard complete else { return nil }
        var update: (players: [MediaPlayer], current: Int?)?
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<newline)
            buffer.removeSubrange(buffer.startIndex...newline)
            guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  let list = object["players"] as? [[String: Any]] else { continue }
            let players = list.compactMap(player)
            artwork = artwork.filter { pid, _ in players.contains { $0.pid == pid } }
            let current = object["current"] as? Int ?? 0
            update = (players, current > 0 ? current : nil)
        }
        return update
    }

    private func player(_ object: [String: Any]) -> MediaPlayer? {
        guard let pid = object["pid"] as? Int, let bundle = object["bundle"] as? String else { return nil }
        if let base64 = object["artwork"] as? String {
            if let data = Data(base64Encoded: base64), let image = NSImage(data: data) {
                artwork[pid] = (image, ArtworkColor.prominent(in: image))
            } else {
                artwork[pid] = nil
            }
        }
        func number(_ key: String) -> Double? { (object[key] as? NSNumber)?.doubleValue }
        let parent = object["parent"] as? String
        let app = parent.flatMap { $0.isEmpty ? nil : $0 } ?? bundle
        var info = NowPlayingInfo()
        info.title = object["title"] as? String ?? ""
        info.artist = object["artist"] as? String ?? ""
        info.album = object["album"] as? String ?? ""
        info.bundleID = app
        info.duration = number("duration") ?? 0
        info.elapsed = number("elapsed") ?? 0
        if let timestamp = number("timestamp") { info.timestamp = Date(timeIntervalSince1970: timestamp) }
        info.rate = number("rate") ?? 1
        info.playing = object["playing"] as? Bool ?? false
        return MediaPlayer(pid: pid, appID: app, client: bundle, name: object["name"] as? String, info: info,
                           artwork: artwork[pid]?.image, artworkColor: artwork[pid]?.color)
    }
}
