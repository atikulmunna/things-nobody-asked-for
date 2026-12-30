import AppKit
import JunkDroidCore

if CommandLine.arguments.contains("--report") {
    // Prints what the app would list. Reads only.
    Task.detached {
        await Report.run()
        exit(0)
    }
    dispatchMain()
}

if let index = CommandLine.arguments.firstIndex(of: "--self-test"), CommandLine.arguments.indices.contains(index + 1) {
    // Open it with "open" so macOS applies JunkDroid's own permissions, not the terminal's.
    try? SelfTest.run().write(toFile: CommandLine.arguments[index + 1], atomically: true, encoding: .utf8)
    exit(0)
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    // The application only holds its delegate weakly.
    withExtendedLifetime(delegate) { application.run() }
}
