// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "PlatformServices",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PlatformServices", targets: ["PlatformServices"]),
    ],
    targets: [
        .target(
            name: "PlatformServices",
            path: "Sources/PlatformServices"),
        .testTarget(
            name: "PlatformServicesTests",
            dependencies: ["PlatformServices"],
            path: "Tests/PlatformServicesTests"),
    ]
)
