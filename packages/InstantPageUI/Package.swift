// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "InstantPageUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InstantPageUI", targets: ["InstantPageUI"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "MessageTextUtils", path: "../MessageTextUtils"),
        .package(name: "DocumentXPC", path: "../DocumentXPC"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "TelegramMediaUtils", path: "../TelegramMediaUtils"),
        .package(name: "LockdownMode", path: "../LockdownMode"),
        .package(name: "AlertsUI", path: "../AlertsUI"),
        .package(name: "AudioPlayerCore", path: "../AudioPlayerCore"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ],
    targets: [
        .target(
            name: "InstantPageUI",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "MessageTextUtils", package: "MessageTextUtils", condition: nil),
                .product(name: "DocumentXPC", package: "DocumentXPC"),
                .product(name: "TelegramMedia", package: "TelegramMedia", condition: nil),
                .product(name: "TelegramMediaUtils", package: "TelegramMediaUtils", condition: nil),
                .product(name: "LockdownMode", package: "LockdownMode", condition: nil),
                .product(name: "AlertsUI", package: "AlertsUI", condition: nil),
                .product(name: "AudioPlayerCore", package: "AudioPlayerCore", condition: nil),
                .product(name: "ChatModeTypes", package: "ChatModeTypes", condition: nil),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
            ],
            path: "Sources/InstantPageUI"),
        .testTarget(
            name: "InstantPageUITests",
            dependencies: [
                "InstantPageUI",
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "MessageTextUtils", package: "MessageTextUtils", condition: nil),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "rnoise", package: "rnoise", condition: nil),
            ],
            path: "Tests/InstantPageUITests"),
    ]
)
