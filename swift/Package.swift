// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "revival",
    platforms: [.macOS("27.0")],
    dependencies: [
        .package(url: "https://github.com/apple/swift-configuration", exact: "1.6.0", traits: []),
    ],
    targets: [
        .executableTarget(
            name: "revival",
            dependencies: [.product(name: "Configuration", package: "swift-configuration")],
            path: "Sources/revival"
        ),
        .testTarget(name: "revivalTests", dependencies: ["revival"], path: "Tests/revivalTests"),
    ]
)
