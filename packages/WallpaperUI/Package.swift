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
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("TGModernGrowingTextView", "../TGModernGrowingTextView"),
    ("FilePanels", "../FilePanels"),
    ("PremiumUI", "../PremiumUI"),
    ("DiceCache", "../DiceCache"),
]

let package = Package(
    name: "WallpaperUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "WallpaperUI", targets: ["WallpaperUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "WallpaperUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/WallpaperUI"),
    ]
)
