// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "InstantPageUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InstantPageUI", targets: ["InstantPageUI"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InstantPageRendering", path: "../InstantPageRendering"),
        .package(name: "GIFPlayer", path: "../GIFPlayer"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
        .package(name: "MediaFetchPolicy", path: "../MediaFetchPolicy"),
        .package(name: "LockdownMode", path: "../LockdownMode"),
        .package(name: "LockdownDialogs", path: "../LockdownDialogs"),
        .package(name: "AudioPlayerCore", path: "../AudioPlayerCore"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ],
    targets: [
        .target(
            name: "InstantPageUI",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "InstantPageRendering", package: "InstantPageRendering"),
                .product(name: "GIFPlayer", package: "GIFPlayer"),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages", condition: nil),
                .product(name: "MediaFetchPolicy", package: "MediaFetchPolicy", condition: nil),
                .product(name: "LockdownMode", package: "LockdownMode", condition: nil),
                .product(name: "LockdownDialogs", package: "LockdownDialogs", condition: nil),
                .product(name: "AudioPlayerCore", package: "AudioPlayerCore", condition: nil),
                .product(name: "ChatModeTypes", package: "ChatModeTypes", condition: nil),
            ],
            path: "Sources/InstantPageUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "InstantPageUITests",
            dependencies: [
                "InstantPageUI",
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "InstantPageRendering", package: "InstantPageRendering"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "rnoise", package: "rnoise", condition: nil),
            ],
            path: "Tests/InstantPageUITests"),
    ]
)
