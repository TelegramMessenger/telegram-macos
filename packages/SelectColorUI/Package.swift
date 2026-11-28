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
    ("AvatarUI", "../AvatarUI"),
    ("LocalAnimations", "../LocalAnimations"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("PremiumStatusUI", "../PremiumStatusUI"),
    ("StarsUI", "../StarsUI"),
    ("WallpaperUI", "../WallpaperUI"),
    ("SceneEffects", "../SceneEffects"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("UniqueGiftBackground", "../UniqueGiftBackground"),
    ("SettingsUI", "../SettingsUI"),
]

let package = Package(
    name: "SelectColorUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "SelectColorUI", targets: ["SelectColorUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "SelectColorUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/SelectColorUI"),
    ]
)
