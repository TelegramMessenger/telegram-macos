// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "LockdownMode",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LockdownMode", targets: ["LockdownMode"]),
    ],
    targets: [
        .target(name: "LockdownMode", dependencies: []),
        .testTarget(name: "LockdownModeTests", dependencies: ["LockdownMode"]),
    ]
)
