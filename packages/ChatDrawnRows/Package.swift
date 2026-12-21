// swift-tools-version:5.9

import PackageDescription
import Foundation

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("ChatCore", "../ChatCore"),
    ("TelegramHelpers", "../TelegramHelpers"),
    ("TelegramMedia", "../TelegramMedia"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("DocumentXPC", "../DocumentXPC"),
    ("HostedRows", "../HostedRows"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("InputDataUI", "../InputDataUI"),
    ("InputTextView", "../InputTextView"),
    ("InstantPageRendering", "../InstantPageRendering"),
    ("LocalAnimations", "../LocalAnimations"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramUtils", "../TelegramUtils"),
    ("UniqueGiftBackground", "../UniqueGiftBackground"),
]

let package = Package(
    name: "ChatDrawnRows",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatDrawnRows", targets: ["ChatDrawnRows"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "ChatDrawnRows",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer"),
            ] + deps.map { .product(name: $0.0, package: $0.0) },
            path: "Sources/ChatDrawnRows"
        ),
    ]
)
