import Foundation
import JunkDroidCore

/// `JunkDroid --report`: the scan as text, for checking the matching without opening the app.
enum Report {
    static func run() async {
        let locations = Locations.live
        let policy = SafetyPolicy(locations: locations, keep: SafetyPolicy.defaultKeep(home: locations.home))
        let start = Date()
        let scanner = AppModel.scanner(locations: locations, policy: policy, includeProtected: false)
        let caches = await scanner.caches()
        let leftovers = await scanner.leftovers()
        func short(_ url: URL) -> String { url.path.replacingOccurrences(of: locations.home.path, with: "~") }

        for (title, kind) in [("CACHES", CacheItem.Kind.rebuilds), ("SLOW TO GET BACK", .slow), ("LOGS", .log)] {
            let items = caches.filter { $0.kind == kind }
            print("\(title)  \(items.reduce(0) { $0 + $1.usage.bytes }.fileSize)")
            for item in items { print("  \(item.usage.bytes.fileSize)  \(item.name)  [\(item.detail)]\(item.usedBy.map { "  IN USE BY \($0)" } ?? "")  \(short(item.url))") }
        }
        print("DOCKER  \(DockerCache(home: locations.home).check())")
        for (title, confidence) in [("LEFTOVERS, LIKELY", Leftover.Confidence.likely), ("LEFTOVERS, NOT SURE", .unsure)] {
            print(title)
            for item in leftovers where item.confidence == confidence {
                print("  \(item.name)  \(item.bytes.fileSize)  (\(item.reason))")
                for file in item.files { print("      \(file.usage.unreadable ? "size unknown" : file.usage.bytes.fileSize)  \(short(file.url))") }
            }
        }
        if let index = CommandLine.arguments.firstIndex(of: "--app"), CommandLine.arguments.indices.contains(index + 1),
           let app = scanner.matcher.apps.first(where: { $0.name == CommandLine.arguments[index + 1] }) {
            print("FILES OF \(app.name)")
            for item in await scanner.files(of: app) { print("  \(item.exact ? "exact" : "name ")  \(item.file.usage.bytes.fileSize)  \(short(item.file.url))") }
        }
        if CommandLine.arguments.contains("--all-apps") {
            print("UNINSTALLING EACH APP ([x] is ticked at first)")
            for app in scanner.matcher.apps where !app.isApple {
                print("  \(app.name)  \(app.bundleID)\(scanner.hasOtherCopy(of: app) ? "  (has another copy)" : "")")
                for item in await scanner.files(of: app) {
                    let note = item.file.usage.personal.map { "  holds \($0)" } ?? (item.file.usage.unreadable ? "  can't look inside" : item.exact ? "" : "  name only")
                    print("      [\(item.startsTicked ? "x" : " ")] \(short(item.file.url))\(note)")
                }
                for url in scanner.keptFiles(of: app) { print("      kept  \(short(url))") }
            }
        }
        print(String(format: "%.1f s", Date().timeIntervalSince(start)))
    }
}
