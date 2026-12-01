// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("EmojiData", "../EmojiData"),
    ("ComponentsUI", "../ComponentsUI"),
    ("TGModernGrowingTextView", "../TGModernGrowingTextView"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("InlineStickers", "../InlineStickers"),
    ("InlineMediaGrid", "../InlineMediaGrid"),
    ("LocalAnimations", "../LocalAnimations"),
    ("GeneralRows", "../GeneralRows"),
    ("InputDataUI", "../InputDataUI"),
    ("AlertsUI", "../AlertsUI"),
    ("AvatarUI", "../AvatarUI"),
    ("FilePanels", "../FilePanels"),
    ("MessageTextUtils", "../MessageTextUtils"),
    ("PremiumStatusUI", "../PremiumStatusUI"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("PerfLab", "../PerfLab"),
]

let package = Package(
    name: "EntertainmentUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "EntertainmentUI", targets: ["EntertainmentUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "EntertainmentUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/EntertainmentUI"),
    ]
)
