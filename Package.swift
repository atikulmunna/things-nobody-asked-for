// swift-tools-version: 6.0
import PackageDescription

let swift5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "JunkDroid",
    platforms: [.macOS("26.0")],
    targets: [
        // Scanning, matching and the safety rules. No UI, so all of it runs against a fake home in tests.
        .target(name: "JunkDroidCore", path: "Sources/JunkDroidCore", swiftSettings: swift5),
        .executableTarget(name: "JunkDroid", dependencies: ["JunkDroidCore"], path: "Sources/JunkDroid",
                          swiftSettings: swift5),
        .testTarget(name: "JunkDroidCoreTests", dependencies: ["JunkDroidCore"],
                    path: "Tests/JunkDroidCoreTests", swiftSettings: swift5),
    ]
)
