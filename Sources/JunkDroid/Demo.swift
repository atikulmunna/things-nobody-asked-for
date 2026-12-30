import AppKit
import JunkDroidCore

/// JUNKDROID_DEMO=1: a made-up home folder and a made-up Trash in a temporary folder, for trying the
/// whole app (cleaning included) without touching real files.
enum Demo {
    static let isOn = ProcessInfo.processInfo.environment["JUNKDROID_DEMO"] != nil
    /// Spotlight leaves a folder with this ending alone.
    static let root = FileManager.default.temporaryDirectory.appendingPathComponent("JunkDroidDemo-\(getpid()).noindex", isDirectory: true)
    /// A made-up Docker. JUNKDROID_DOCKER=off pretends it isn't running.
    nonisolated(unsafe) private static var dockerUnused: Int64 = 3_400_000_000
    static var dockerState: DockerCache.State {
        ProcessInfo.processInfo.environment["JUNKDROID_DOCKER"] == "off" ? .notRunning : .ready(unused: dockerUnused, in: engine)
    }
    private static let engine: DockerCache.Engine = FileManager.default.fileExists(atPath: "/Applications/Docker.app") ? .docker : .orbStack
    static func clearDocker() -> Result<Int64, DockerCache.Problem> {
        sleep(2)
        defer { dockerUnused = 0 }
        return .success(dockerUnused)
    }

    /// Pretends Firefox is open.
    static let running = ["org.mozilla.firefox"]
    static var locations: Locations {
        Locations(home: root.appendingPathComponent("home"), applicationFolders: [root.appendingPathComponent("Applications")])
    }

    /// JUNKDROID_DEMO=pick selects things, JUNKDROID_DEMO=clean plays a cleanup by itself, and JUNKDROID_DEMO=undo then takes it back.
    /// JUNKDROID_DEMO=ask stops at the question asked before clearing Docker's build cache.
    /// JUNKDROID_DEMO=update shows a made-up new version, and JUNKDROID_DEMO=install the question about it.
    @MainActor static func autoplay(_ model: AppModel, _ updater: Updater) async {
        guard let play = ProcessInfo.processInfo.environment["JUNKDROID_DEMO"] else { return }
        if ["update", "install"].contains(play) {
            updater.pretend(Update(version: "9.9.9", build: 999, tag: "junkdroid-v9.9.9", file: "JunkDroid-9.9.9.dmg", notes: "The droid chews with its mouth closed."))
            updater.asks = play == "install"
        }
        guard ["pick", "clean", "undo", "ask"].contains(play) else { return }
        func wait(for phase: AppModel.Phase) async { while model.phase != phase { try? await Task.sleep(for: .milliseconds(50)) } }
        await wait(for: .ready)
        try? await Task.sleep(for: .seconds(1))
        switch model.page {
        case .caches: model.pickedCaches = Set(model.caches.filter { !model.isBusy($0) }.map(\.url))
        case .docker:
            if play == "ask" { model.clean() } else if play != "pick" { model.clearDocker() }
            return
        case .leftovers: model.pickedLeftovers = Set(model.leftovers.filter { play != "pick" || $0.confidence == .likely }.flatMap(\.files).map(\.url))
        case .uninstall:
            model.choose(model.apps.first { $0.name == "Zed" })
            while model.isFindingRelated { try? await Task.sleep(for: .milliseconds(50)) }
        }
        if play == "pick" { return }
        try? await Task.sleep(for: .seconds(1))
        model.clean()
        await wait(for: .done)
        guard play == "undo" else { return }
        try? await Task.sleep(for: .seconds(2))
        model.undo()
    }

    /// The real app behind a stand-in. Asking macOS for a stand-in's own icon would make it count as an installed app.
    static func original(of url: URL) -> URL {
        url.pathExtension == "app" ? URL(fileURLWithPath: "/Applications/\(url.lastPathComponent)") : url
    }

    static func prepare() {
        let files = FileManager.default
        try? files.removeItem(at: root)
        func write(_ path: String, _ megabytes: Double, daysOld: Double = 60) {
            let url = root.appendingPathComponent("home/\(path)")
            try? files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(repeating: 7, count: Int(megabytes * 1_048_576)).write(to: url)
            try? files.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -daysOld * 86400)], ofItemAtPath: url.path)
        }
        // Stand-ins with the real apps' IDs and icons.
        for name in ["Brave Browser", "Firefox", "PyCharm", "Zed", "Ghostty", "IINA", "Docker", "OrbStack"] {
            let real = URL(fileURLWithPath: "/Applications/\(name).app/Contents")
            guard let info = NSDictionary(contentsOf: real.appendingPathComponent("Info.plist")) else { continue }
            let fake = root.appendingPathComponent("Applications/\(name).app/Contents")
            try? files.createDirectory(at: fake.appendingPathComponent("Resources"), withIntermediateDirectories: true)
            try? info.write(to: fake.appendingPathComponent("Info.plist"))
            // Finder marks an app without a program as broken.
            try? files.createDirectory(at: fake.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
            if let program = info["CFBundleExecutable"] as? String {
                try? files.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: fake.appendingPathComponent("MacOS/\(program)"))
            }
            if var icon = info["CFBundleIconFile"] as? String {
                if !icon.hasSuffix(".icns") { icon += ".icns" }
                try? files.copyItem(at: real.appendingPathComponent("Resources/\(icon)"), to: fake.appendingPathComponent("Resources/\(icon)"))
            }
        }
        write("Library/Caches/BraveSoftware/x", 22)
        write("Library/Caches/com.mitchellh.ghostty/x", 11)
        write("Library/Caches/Firefox/x", 10)
        write("Library/Caches/pip/x", 5.5)
        write("Library/Caches/Homebrew/x", 3)
        write("Library/Caches/com.colliderli.iina/x", 1.5)
        write("Library/Caches/com.spotify.client/x", 9)
        write(".cache/uv/x", 30)
        write(".cache/roboflow/x", 4)
        write("Library/Logs/Zed/x", 1.2)
        write("Library/Application Support/BraveSoftware/x", 1)
        write("Library/Application Support/Zed/x", 2)
        write("Library/Preferences/dev.zed.Zed.plist", 0.01)
        write("Library/Application Support/Code/x", 12)
        write("Library/Caches/com.microsoft.VSCode/x", 2)
        write("Library/Preferences/com.microsoft.VSCode.plist", 0.01)
        write("Library/Application Support/boringNotch/x", 0.1)
        write("Library/Preferences/theboringteam.boringnotch.plist", 0.01)
        write("Library/HTTPStorages/ch.protonvpn.mac/x", 0.3)
        write("Library/Application Support/Mystery/x", 0.7)
    }

    static let trash: @Sendable (URL) throws -> URL = { url in
        let folder = root.appendingPathComponent("trash/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }
}
