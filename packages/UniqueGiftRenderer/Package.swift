// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "UniqueGiftRenderer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "UniqueGiftRenderer", targets: ["UniqueGiftRenderer"]),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "UniqueGiftRenderer",
            dependencies: [],
            path: "Sources/UniqueGiftRenderer"),
        .testTarget(
            name: "UniqueGiftRendererTests",
            dependencies: ["UniqueGiftRenderer"],
            path: "Tests/UniqueGiftRendererTests"),
    ]
)
