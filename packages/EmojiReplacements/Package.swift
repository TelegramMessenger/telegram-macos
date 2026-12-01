// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "EmojiReplacements",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "EmojiReplacements", targets: ["EmojiReplacements"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "EmojiReplacements",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/EmojiReplacements"),
    ]
)
