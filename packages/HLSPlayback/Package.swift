// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "HLSPlayback",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "HLSPlayback", targets: ["HLSPlayback"]),
    ],
    dependencies: [.package(path: "../AdaptiveStreaming")],
    targets: [
        .target(
            name: "HLSPlayback",
            dependencies: ["AdaptiveStreaming"],
            path: "Sources/HLSPlayback"),
        .testTarget(
            name: "HLSPlaybackTests",
            dependencies: ["HLSPlayback"],
            path: "Tests/HLSPlaybackTests"),
    ]
)
