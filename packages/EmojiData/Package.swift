// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "EmojiData",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "EmojiData", targets: ["EmojiData"]),
    ],
    targets: [
        .target(
            name: "EmojiData",
            path: "Sources/EmojiData",
            swiftSettings: [
                .unsafeFlags(["-Xfrontend", "-disable-autolink-framework", "-Xfrontend", "CryptoKit"]),
            ],
            linkerSettings: [
                .unsafeFlags(["-weak_framework", "CryptoKit"]),
            ]),
        .testTarget(
            name: "EmojiDataTests",
            dependencies: ["EmojiData"],
            path: "Tests/EmojiDataTests"),
    ]
)
