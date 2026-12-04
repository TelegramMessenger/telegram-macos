// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "ChatHistoryModel",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatHistoryModel", targets: ["ChatHistoryModel"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "InlineStickers", path: "../InlineStickers"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "MessageUtils", path: "../MessageUtils"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "TelegramMediaUtils", path: "../TelegramMediaUtils"),
        .package(name: "InputTextView", path: "../InputTextView"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ],
    targets: [
        .target(
            name: "ChatHistoryModel",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "InlineStickers", package: "InlineStickers"),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "ChatModeTypes", package: "ChatModeTypes", condition: nil),
                .product(name: "MessageUtils", package: "MessageUtils", condition: nil),
                .product(name: "TelegramMedia", package: "TelegramMedia", condition: nil),
                .product(name: "TelegramMediaUtils", package: "TelegramMediaUtils", condition: nil),
                .product(name: "InputTextView", package: "InputTextView", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/ChatHistoryModel",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "ChatHistoryModelTests",
            dependencies: [
                "ChatHistoryModel",
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Tests/ChatHistoryModelTests"),
    ]
)
