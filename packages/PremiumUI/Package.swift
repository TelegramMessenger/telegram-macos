// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "PremiumUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PremiumUI", targets: ["PremiumUI"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "HiddenChats", path: "../HiddenChats"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "GeneralRows", path: "../GeneralRows"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "AvatarUI", path: "../AvatarUI"),
        .package(name: "AlertsUI", path: "../AlertsUI"),
        .package(name: "LocalAnimations", path: "../LocalAnimations"),
        .package(name: "SceneEffects", path: "../SceneEffects"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "InAppPurchaseManager", path: "../InAppPurchaseManager"),
        .package(name: "InlineStickers", path: "../InlineStickers"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
    ],
    targets: [
        .target(
            name: "PremiumUI",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "HiddenChats", package: "HiddenChats", condition: nil),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "GeneralRows", package: "GeneralRows", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "AvatarUI", package: "AvatarUI", condition: nil),
                .product(name: "AlertsUI", package: "AlertsUI", condition: nil),
                .product(name: "LocalAnimations", package: "LocalAnimations", condition: nil),
                .product(name: "SceneEffects", package: "SceneEffects", condition: nil),
                .product(name: "TelegramMedia", package: "TelegramMedia", condition: nil),
                .product(name: "InAppPurchaseManager", package: "InAppPurchaseManager", condition: nil),
                .product(name: "InlineStickers", package: "InlineStickers", condition: nil),
                .product(name: "ChatModeTypes", package: "ChatModeTypes", condition: nil),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
            ],
            path: "Sources/PremiumUI"),
    ]
)
