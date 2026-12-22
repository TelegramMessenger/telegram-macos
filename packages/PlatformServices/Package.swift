// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "PlatformServices",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PlatformServices", targets: ["PlatformServices"]),
        .library(name: "PlatformLinux", targets: ["PlatformLinux"]),
        .library(name: "PlatformWindows", targets: ["PlatformWindows"]),
    ],
    targets: [
        .target(name: "PlatformServices"),
        .target(name: "PlatformLinux", dependencies: ["PlatformServices"]),
        .target(name: "PlatformWindows", dependencies: ["PlatformServices"]),
        .testTarget(name: "PlatformServicesTests", dependencies: ["PlatformServices"]),
        .testTarget(name: "PlatformLinuxTests", dependencies: ["PlatformLinux", "PlatformServices"], exclude: ["Fixtures"]),
        .testTarget(name: "PlatformWindowsTests", dependencies: ["PlatformServices", "PlatformWindows"]),
    ]
)
