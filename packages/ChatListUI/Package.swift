// swift-tools-version:5.9

import Foundation
import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("PerfLab", "../PerfLab"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("InlineStickers", "../InlineStickers"),
    ("TelegramUtils", "../TelegramUtils"),
    ("FocusFilterCore", "../FocusFilterCore"),
    ("HiddenChats", "../HiddenChats"),
    ("LottiePlayer", "../LottiePlayer"),
    ("SoundEffects", "../SoundEffects"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("MediaFetchPolicy", "../MediaFetchPolicy"),
    ("MediaFileSaving", "../MediaFileSaving"),
    ("FetchManager", "../FetchManager"),
    ("LocalAnimations", "../LocalAnimations"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("BasicAlerts", "../BasicAlerts"),
    ("LockdownDialogs", "../LockdownDialogs"),
    ("AvatarUI", "../AvatarUI"),
    ("MessageUtils", "../MessageUtils"),
    ("MessageTextUtils", "../MessageTextUtils"),
    ("PremiumStatusViews", "../PremiumStatusViews"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("InputTextView", "../InputTextView"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("AppAnalytics", "../AppAnalytics"),
    ("RevealOptions", "../RevealOptions"),
]

let benchSettings: [SwiftSetting] = ProcessInfo.processInfo.environment["LOOM_BENCH"] == "1" ? [.define("LOOM_BENCH")] : []

let package = Package(
    name: "ChatListUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatListUI", targets: ["ChatListUI"]),
    ],
    dependencies: [
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) } + [
        .package(name: "TLottie", path: "../TLottie"),
        .package(name: "GalleryUI", path: "../GalleryUI"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ],
    targets: [
        .target(
            name: "ChatListUI",
            dependencies: [
                .product(name: "MessageDateFormatting", package: "MessageUtils"),
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "LoomAssetClient", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/ChatListUI",
            exclude: ["Loom"],
            swiftSettings: benchSettings, plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "ChatListUITests",
            dependencies: [
                "ChatListUI",
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "ChatHistoryModel", package: "ChatHistoryModel"),
                .product(name: "GalleryUI", package: "GalleryUI"),
                .product(name: "LottiePlayer", package: "LottiePlayer", condition: nil),
                .product(name: "TLottie", package: "TLottie", condition: nil),
                .product(name: "LocalAnimations", package: "LocalAnimations", condition: nil),
                .product(name: "RevealOptions", package: "RevealOptions", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "MessageTextUtils", package: "MessageTextUtils", condition: nil),
                .product(name: "TelegramMediaUtils", package: "TelegramMediaUtils", condition: nil),
                .product(name: "rnoise", package: "rnoise"),
                .product(name: "LoomCompiler", package: "Loom"),
            ],
            path: "Tests/ChatListUITests"),
    ]
)
