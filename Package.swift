// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Mergrove",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "Mergrove"),
        .testTarget(name: "MergroveTests", dependencies: ["Mergrove"]),
    ]
)
