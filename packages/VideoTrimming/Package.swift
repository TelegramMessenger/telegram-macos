// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "VideoTrimming",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "VideoTrimming", targets: ["VideoTrimming"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "Loom", path: "../Loom"),
    ],
    targets: [
        .target(
            name: "VideoTrimming",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/VideoTrimming"),
    ]
)
