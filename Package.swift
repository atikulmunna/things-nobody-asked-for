// swift-tools-version: 6.0
import PackageDescription

// macToys: the Glass tools in one menu bar app, like PowerToys on Windows. Each tool is its own
// module, so their internal names (Prefs, HotKeyCenter, PanelController...) stay apart.
let swift5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "macToys",
    platforms: [.macOS("26.0")],
    dependencies: [
        // The terminal emulator for Xcode Terminal (MIT).
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", from: "1.2.0"),
    ],
    targets: [
        .target(name: "MacToysKit", path: "Sources/MacToysKit", swiftSettings: swift5),
        .target(name: "ClipboardTool", dependencies: ["MacToysKit"], path: "Sources/ClipboardTool", swiftSettings: swift5),
        .target(name: "NotchTool", dependencies: ["MacToysKit"], path: "Sources/NotchTool", swiftSettings: swift5),
        .target(name: "PinTool", dependencies: ["MacToysKit"], path: "Sources/PinTool", swiftSettings: swift5),
        .target(name: "RingTool", dependencies: ["MacToysKit"], path: "Sources/RingTool", swiftSettings: swift5),
        .target(
            name: "TerminalTool",
            dependencies: ["MacToysKit", .product(name: "SwiftTerm", package: "SwiftTerm")],
            path: "Sources/TerminalTool",
            swiftSettings: swift5
        ),
        .executableTarget(
            name: "macToys",
            dependencies: ["MacToysKit", "ClipboardTool", "NotchTool", "PinTool", "RingTool", "TerminalTool"],
            path: "Sources/macToys",
            swiftSettings: swift5,
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
    ]
)
