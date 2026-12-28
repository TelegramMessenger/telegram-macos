// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "UniqueGiftRenderer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "UniqueGiftRenderer", targets: ["UniqueGiftRenderer"]),
        .library(name: "GiftBackgroundTestSupport", targets: ["GiftBackgroundTestSupport"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ],
    targets: [
        .target(name: "UniqueGiftRenderer", dependencies: [
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "TelegramRust", package: "TelegramRust"),
        ]),
        .target(name: "GiftBackgroundTestSupport", dependencies: ["UniqueGiftRenderer"]),
        .testTarget(name: "UniqueGiftRendererTests", dependencies: ["GiftBackgroundTestSupport", "UniqueGiftRenderer"]),
    ]
)
