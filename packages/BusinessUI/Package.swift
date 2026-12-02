// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "BusinessUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "BusinessUI", targets: ["BusinessUI"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "HiddenChats", path: "../HiddenChats"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "PremiumStatusUI", path: "../PremiumStatusUI"),
        .package(name: "ShortPeerRow", path: "../ShortPeerRow"),
        .package(name: "AvatarUI", path: "../AvatarUI"),
        .package(name: "AlertsUI", path: "../AlertsUI"),
        .package(name: "TelegramMediaUtils", path: "../TelegramMediaUtils"),
        .package(name: "LocalAnimations", path: "../LocalAnimations"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "MessageTextUtils", path: "../MessageTextUtils"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ],
    targets: [
        .target(
            name: "BusinessUI",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "HiddenChats", package: "HiddenChats"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "PremiumStatusUI", package: "PremiumStatusUI"),
                .product(name: "ShortPeerRow", package: "ShortPeerRow", condition: nil),
                .product(name: "AvatarUI", package: "AvatarUI", condition: nil),
                .product(name: "AlertsUI", package: "AlertsUI", condition: nil),
                .product(name: "TelegramMediaUtils", package: "TelegramMediaUtils", condition: nil),
                .product(name: "LocalAnimations", package: "LocalAnimations", condition: nil),
                .product(name: "ChatModeTypes", package: "ChatModeTypes", condition: nil),
                .product(name: "MessageTextUtils", package: "MessageTextUtils", condition: nil),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ],
            path: "Sources/BusinessUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "BusinessUITests",
            dependencies: [
                "BusinessUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ]),
    ]
)
