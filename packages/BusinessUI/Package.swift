// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "BusinessUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "BusinessUI", targets: ["BusinessUI"]),
    ],
    dependencies: [
        .package(name: "FeatureNavigation", path: "../FeatureNavigation"),
        .package(name: "HiddenChatHooks", path: "../HiddenChatHooks"),
        .package(name: "PeerAvatarHooks", path: "../PeerAvatarHooks"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "BasicAlerts", path: "../BasicAlerts"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ],
    targets: [
        .target(
            name: "BusinessUI",
            dependencies: [
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                .product(name: "HiddenChatHooks", package: "HiddenChatHooks"),
                .product(name: "PeerAvatarHooks", package: "PeerAvatarHooks"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "BasicAlerts", package: "BasicAlerts", condition: nil),
                .product(name: "ChatModeTypes", package: "ChatModeTypes", condition: nil),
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
