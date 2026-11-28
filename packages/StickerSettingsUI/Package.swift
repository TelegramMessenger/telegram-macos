// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("GeneralRows", "../GeneralRows"),
    ("InputDataUI", "../InputDataUI"),
    ("AlertsUI", "../AlertsUI"),
    ("LocalAnimations", "../LocalAnimations"),
    ("PremiumUI", "../PremiumUI"),
    ("Reactions", "../Reactions"),
    ("DiceCache", "../DiceCache"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
]

let package = Package(
    name: "StickerSettingsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "StickerSettingsUI", targets: ["StickerSettingsUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "StickerSettingsUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/StickerSettingsUI"),
    ]
)
