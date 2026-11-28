// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "ChatHistoryModel",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatHistoryModel", targets: ["ChatHistoryModel"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "HiddenChats", path: "../HiddenChats"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "Translate", path: "../Translate"),
        .package(name: "MessageUtils", path: "../MessageUtils"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "TelegramMediaUtils", path: "../TelegramMediaUtils"),
        .package(name: "MessageTextUtils", path: "../MessageTextUtils"),
        .package(name: "LocalAnimations", path: "../LocalAnimations"),
        .package(name: "InputTextView", path: "../InputTextView"),
        .package(name: "GeneralRows", path: "../GeneralRows"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "ImageCanvasUI", path: "../ImageCanvasUI"),
        .package(name: "TGModernGrowingTextView", path: "../TGModernGrowingTextView"),
        .package(name: "DiceCache", path: "../DiceCache"),
        .package(name: "EmojiReplacements", path: "../EmojiReplacements"),
        .package(name: "AvatarUI", path: "../AvatarUI"),
    ],
    targets: [
        .target(
            name: "ChatHistoryModel",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "HiddenChats", package: "HiddenChats", condition: nil),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "ChatModeTypes", package: "ChatModeTypes", condition: nil),
                .product(name: "Translate", package: "Translate", condition: nil),
                .product(name: "MessageUtils", package: "MessageUtils", condition: nil),
                .product(name: "TelegramMedia", package: "TelegramMedia", condition: nil),
                .product(name: "TelegramMediaUtils", package: "TelegramMediaUtils", condition: nil),
                .product(name: "MessageTextUtils", package: "MessageTextUtils", condition: nil),
                .product(name: "LocalAnimations", package: "LocalAnimations", condition: nil),
                .product(name: "InputTextView", package: "InputTextView", condition: nil),
                .product(name: "GeneralRows", package: "GeneralRows", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "ImageCanvasUI", package: "ImageCanvasUI", condition: nil),
                .product(name: "TGModernGrowingTextView", package: "TGModernGrowingTextView", condition: nil),
                .product(name: "DiceCache", package: "DiceCache", condition: nil),
                .product(name: "EmojiReplacements", package: "EmojiReplacements", condition: nil),
                .product(name: "AvatarUI", package: "AvatarUI", condition: nil),
            ],
            path: "Sources/ChatHistoryModel"),
        .testTarget(
            name: "ChatHistoryModelTests",
            dependencies: [
                "ChatHistoryModel",
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Tests/ChatHistoryModelTests"),
    ]
)
