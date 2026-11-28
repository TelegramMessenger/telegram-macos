// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("GeneralRows", "../GeneralRows"),
    ("InputDataUI", "../InputDataUI"),
    ("AvatarUI", "../AvatarUI"),
    ("AlertsUI", "../AlertsUI"),
    ("TelegramMedia", "../TelegramMedia"),
    ("LocalAnimations", "../LocalAnimations"),
    ("InputTextView", "../InputTextView"),
    ("StatisticsUI", "../StatisticsUI"),
    ("AffiliateUI", "../AffiliateUI"),
    ("StarsUI", "../StarsUI"),
    ("BoostUI", "../BoostUI"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("GraphCore", "../../submodules/telegram-ios/submodules/GraphCore"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("AppAnalytics", "../AppAnalytics"),
]

let package = Package(
    name: "MonetizationUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MonetizationUI", targets: ["MonetizationUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "MonetizationUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/MonetizationUI")
    ]
)
