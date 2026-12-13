// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "revival",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "revival", targets: ["RevivalCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-configuration", exact: "1.6.0", traits: []),
        .package(url: "https://github.com/ordo-one/package-benchmark", exact: "1.43.4"),
    ],
    targets: [
        .target(
            name: "revival",
            dependencies: [.product(name: "Configuration", package: "swift-configuration")],
            path: "Sources/revival",
            exclude: ["main.swift"]
        ),
        .executableTarget(
            name: "RevivalCLI",
            dependencies: ["revival"],
            path: "Sources/revival",
            sources: ["main.swift"]
        ),
        .executableTarget(
            name: "RevivalBenchmarks",
            dependencies: ["revival", .product(name: "Benchmark", package: "package-benchmark")],
            path: "Benchmarks/RevivalBenchmarks",
            plugins: [.plugin(name: "BenchmarkPlugin", package: "package-benchmark")]
        ),
        .testTarget(name: "revivalTests", dependencies: ["revival"], path: "Tests/revivalTests"),
    ]
)
