// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("LoomTelegramAPI", "../LoomTelegramAPI"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("AppAnalytics", "../AppAnalytics"),
    ("InputTextView", "../InputTextView"),
    ("LocalAnimations", "../LocalAnimations"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
]

let package = Package(
    name: "ChannelSettingsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChannelSettingsUI", targets: ["ChannelSettingsUI"]),
    ],
    dependencies: [
        .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "ChannelSettingsUI",
            dependencies: [
                .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomGeometry", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"), .product(name: "PlatformServices", package: "PlatformServices"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/ChannelSettingsUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    ]
)
