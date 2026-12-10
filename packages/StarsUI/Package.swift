// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("UniqueGiftBackground", "../UniqueGiftBackground"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("InlineStickers", "../InlineStickers"),
    ("TelegramUtils", "../TelegramUtils"),
    ("InputDataUI", "../InputDataUI"),
    ("HiddenChatHooks", "../HiddenChatHooks"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("AvatarUI", "../AvatarUI"),
    ("ModalAlerts", "../ModalAlerts"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("PremiumStatusViews", "../PremiumStatusViews"),
    ("SceneEffects", "../SceneEffects"),
    ("InAppPurchaseManager", "../InAppPurchaseManager"),
    ("InputTextView", "../InputTextView"),
    ("ShortPeerRow", "../ShortPeerRow"),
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
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "StarsUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/StarsUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "StarsUITests",
            dependencies: [
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                "StarsUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "TelegramMedia", package: "TelegramMedia"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "rnoise", package: "rnoise"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Tests/StarsUITests"),
    ]
)
