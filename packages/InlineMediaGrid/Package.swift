// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "InlineMediaGrid",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InlineMediaGrid", targets: ["InlineMediaGrid"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
        .package(name: "GIFContainer", path: "../GIFContainer"),
        .package(name: "MediaFetchPolicy", path: "../MediaFetchPolicy"),
        .package(name: "VideoPreload", path: "../VideoPreload"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "InlineStickers", path: "../InlineStickers"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ],
    targets: [
        .target(
            name: "InlineMediaGrid",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages", condition: nil),
                .product(name: "GIFContainer", package: "GIFContainer", condition: nil),
                .product(name: "MediaFetchPolicy", package: "MediaFetchPolicy", condition: nil),
                .product(name: "VideoPreload", package: "VideoPreload"),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "InlineStickers", package: "InlineStickers"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/InlineMediaGrid"),
        .testTarget(
            name: "InlineMediaGridTests",
            dependencies: [
                "InlineMediaGrid",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "rnoise", package: "rnoise", condition: nil),
            ],
            path: "Tests/InlineMediaGridTests"),
    ]
)
