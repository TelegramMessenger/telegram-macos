// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("AppAnalytics", "../AppAnalytics"),
]

let package = Package(
    name: "ChannelSettingsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChannelSettingsUI", targets: ["ChannelSettingsUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "ChannelSettingsUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomGeometry", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/ChannelSettingsUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "ChannelSettingsUITests", dependencies: ["ChannelSettingsUI", .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "LoomCore", package: "Loom")]),
    ]
)
