// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "revival",
    platforms: [.macOS("27.0")],
    targets: [
        .executableTarget(name: "revival", path: "Sources/revival"),
        .testTarget(name: "revivalTests", dependencies: ["revival"], path: "Tests/revivalTests"),
    ]
)
