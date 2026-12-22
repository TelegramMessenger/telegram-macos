// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "PremiumUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PremiumUI", targets: ["PremiumUI"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "FeatureNavigation", path: "../FeatureNavigation"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "SceneEffects", path: "../SceneEffects"),
        .package(name: "MediaPlayerCore", path: "../MediaPlayerCore"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ],
    targets: [
        .target(
            name: "PremiumUI",
            dependencies: [
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "SceneEffects", package: "SceneEffects", condition: nil),
                .product(name: "MediaPlayerCore", package: "MediaPlayerCore", condition: nil),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes", condition: nil), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ],
            path: "Sources/PremiumUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "PremiumUITests",
            dependencies: [
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                "PremiumUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ]),
    ]
)
