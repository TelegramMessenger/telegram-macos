// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "VideoPreload",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "VideoPreload", targets: ["VideoPreload"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "HLSPlayback", path: "../HLSPlayback"),
    ],
    targets: [
        .target(
            name: "VideoPreload",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "HLSPlayback", package: "HLSPlayback"),
            ],
            path: "Sources/VideoPreload"),
    ]
)
