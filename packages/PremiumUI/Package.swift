// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "PremiumUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PremiumUI", targets: ["PremiumUI"]),
    ],
    dependencies: ["PlatformServices", "FeatureNavigation", "Loom", "LoomTelegram", "SharedCore", "AppAnalytics", "TelegramTheme", "TelegramContext", "TelegramUtils", "InputDataUI", "SceneEffects", "MediaPlayerCore", "InlineStickerLayer", "ChatModeTypes", "TelegramMedia", "TelegramCoreBackend", "LoomTelegramAPI"].map { .package(name: $0, path: "../" + $0) },
    targets: [
        .target(
            name: "PremiumUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "SceneEffects", package: "SceneEffects", condition: nil),
                .product(name: "MediaPlayerCore", package: "MediaPlayerCore", condition: nil),
                .product(name: "ChatModeTypes", package: "ChatModeTypes", condition: nil),
                .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            ] + ["PlatformServices", "FeatureNavigation", "LoomTelegram", "LoomTelegramAPI", "SharedCore", "InlineStickerLayer", "TelegramMedia"].map { .product(name: $0, package: $0) },
            path: "Sources/PremiumUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "PremiumUITests",
            dependencies: [
                "PremiumUI",
                .product(name: "LoomCore", package: "Loom"),
            ] + ["FeatureNavigation", "SharedCore", "TelegramContext", "AppAnalytics", "ChatModeTypes", "InputDataUI"].map { .product(name: $0, package: $0) }),
    ]
)
