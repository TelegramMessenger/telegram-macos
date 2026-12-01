// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("MessageUtils", "../MessageUtils"),
    ("LocalAnimations", "../LocalAnimations"),
    ("GeneralRows", "../GeneralRows"),
    ("AudioPlayerCore", "../AudioPlayerCore"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("GalleryUI", "../GalleryUI"),
    ("ChatUI", "../ChatUI"),
    ("PeerMediaUI", "../PeerMediaUI"),
]

let package = Package(
    name: "AudioPlayerUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AudioPlayerUI", targets: ["AudioPlayerUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "AudioPlayerUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/AudioPlayerUI"),
    ]
)
