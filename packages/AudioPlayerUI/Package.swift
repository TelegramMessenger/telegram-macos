// swift-tools-version:5.9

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
    ("InputDataUI", "../InputDataUI"),
    ("AudioPlayerCore", "../AudioPlayerCore"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
]

let package = Package(
    name: "AudioPlayerUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AudioPlayerUI", targets: ["AudioPlayerUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "AudioPlayerUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/AudioPlayerUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "AudioPlayerUITests",
            dependencies: [
                "AudioPlayerUI",
                .product(name: "AudioPlayerCore", package: "AudioPlayerCore"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/AudioPlayerUITests"),
    ]
)
