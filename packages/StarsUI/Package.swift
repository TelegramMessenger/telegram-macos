// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("HiddenChats", "../HiddenChats"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("UniqueGiftBackground", "../UniqueGiftBackground"),
    ("PerfLab", "../PerfLab"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("GeneralRows", "../GeneralRows"),
    ("InputDataUI", "../InputDataUI"),
    ("AvatarUI", "../AvatarUI"),
    ("AlertsUI", "../AlertsUI"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("LocalAnimations", "../LocalAnimations"),
    ("PremiumStatusUI", "../PremiumStatusUI"),
    ("SceneEffects", "../SceneEffects"),
    ("DustLayer", "../DustLayer"),
    ("InAppPurchaseManager", "../InAppPurchaseManager"),
    ("PremiumUI", "../PremiumUI"),
    ("LokiRng", "../../submodules/telegram-ios/submodules/Utils/LokiRng"),
    ("InputTextView", "../InputTextView"),
    ("SelectPeersUI", "../SelectPeersUI"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("CalendarUI", "../CalendarUI"),
    ("MessageUtils", "../MessageUtils"),
    ("AppAnalytics", "../AppAnalytics"),
]

let package = Package(
    name: "StarsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "StarsUI", targets: ["StarsUI"]),
    ],
    dependencies: [
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "StarsUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/StarsUI"),
        .testTarget(
            name: "StarsUITests",
            dependencies: [
                "StarsUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/StarsUITests"),
    ]
)
