// swift-tools-version:5.9

import PackageDescription
import Foundation

let benchSettings: [SwiftSetting] = ProcessInfo.processInfo.environment["LOOM_BENCH"] == "1" ? [.define("LOOM_BENCH")] : []

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("HiddenChats", "../HiddenChats"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("DiceCache", "../DiceCache"),
    ("Reactions", "../Reactions"),
    ("TelegramUtils", "../TelegramUtils"),
    ("InputDataUI", "../InputDataUI"),
    ("AlertsUI", "../AlertsUI"),
    ("AvatarUI", "../AvatarUI"),
    ("LocalAnimations", "../LocalAnimations"),
    ("AppAnalytics", "../AppAnalytics"),
    ("ChatUI", "../ChatUI"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("InputTextView", "../InputTextView"),
    ("TGModernGrowingTextView", "../TGModernGrowingTextView"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("InlineStickers", "../InlineStickers"),
    ("SceneEffects", "../SceneEffects"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("EntertainmentUI", "../EntertainmentUI"),
    ("MediaRecorderUI", "../MediaRecorderUI"),
    ("FilePanels", "../FilePanels"),
    ("TelegramCallsCore", "../TelegramCallsCore"),
    ("StarsUI", "../StarsUI"),
    ("SelectPeersUI", "../SelectPeersUI"),
    ("PremiumStatusUI", "../PremiumStatusUI"),
    ("TelegramMediaPlayer", "../../submodules/telegram-ios/submodules/MediaPlayer"),
    ("MessageUtils", "../MessageUtils"),
    ("EmojiReplacements", "../EmojiReplacements"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("PerfLab", "../PerfLab"),
]

let package = Package(
    name: "StoriesUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "StoriesUI", targets: ["StoriesUI"]),
    ],
    dependencies: [
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "StoriesUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/StoriesUI",
            exclude: ["Loom"],
            swiftSettings: benchSettings, plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "StoriesUITests",
            dependencies: [
                "StoriesUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LocalAnimations", package: "LocalAnimations", condition: nil),
                .product(name: "AvatarUI", package: "AvatarUI", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "rnoise", package: "rnoise"),
                .product(name: "LoomCompiler", package: "Loom"),
            ],
            path: "Tests/StoriesUITests"),
    ]
)
