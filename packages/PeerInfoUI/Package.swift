// swift-tools-version:5.9

import PackageDescription
import Foundation

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("HostedRows", "../HostedRows"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("InlineStickers", "../InlineStickers"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramLinks", "../TelegramLinks"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("LocalAnimations", "../LocalAnimations"),
    ("AvatarUI", "../AvatarUI"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("HiddenChatHooks", "../HiddenChatHooks"),
    ("InputTextView", "../InputTextView"),
    ("AlertsUI", "../AlertsUI"),
    ("LockdownDialogs", "../LockdownDialogs"),
    ("LockdownMode", "../LockdownMode"),
    ("MessageUtils", "../MessageUtils"),
    ("MetalEngine", "../../submodules/telegram-ios/submodules/MetalEngine"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("PremiumStatusViews", "../PremiumStatusViews"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("AppAnalytics", "../AppAnalytics"),
]

let benchSettings: [SwiftSetting] = ProcessInfo.processInfo.environment["LOOM_BENCH"] == "1" ? [.define("LOOM_BENCH")] : []

let package = Package(
    name: "PeerInfoUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PeerInfoUI", targets: ["PeerInfoUI"]),
    ],
    dependencies: [
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "PeerMediaUI", path: "../PeerMediaUI"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "PeerInfoUI",
            dependencies: [
                .product(name: "FeatureBadgeArtwork", package: "TelegramTheme"),
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "ProfileMusicAnalysis", package: "TelegramMedia"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PeerInfoUI",
            exclude: ["Loom"],
            swiftSettings: benchSettings, plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "PeerInfoUITests",
            dependencies: [
                "PeerInfoUI",
                .product(name: "HostedRows", package: "HostedRows"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "TelegramMedia", package: "TelegramMedia"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "PeerMediaUI", package: "PeerMediaUI"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/PeerInfoUITests"),
    ]
)
