// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "ChatModeTypes",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatPermissions", targets: ["ChatPermissions"]),
        .library(name: "ChatModeTypes", targets: ["ChatModeTypes"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "TelegramLinks", path: "../TelegramLinks"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "OnDeviceSpeech", path: "../OnDeviceSpeech"),
    ],
    targets: [
        .target(
            name: "ChatPermissions",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LocalizedDateFormatting", package: "TelegramUtils"),
                .product(name: "RepliesPeerIds", package: "TelegramUtils"),
            ]),
        .target(
            name: "ChatModeTypes",
            dependencies: [
                "ChatPermissions",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LocalizedDateFormatting", package: "TelegramUtils"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "TelegramLinks", package: "TelegramLinks"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer"),
                .product(name: "OnDeviceSpeech", package: "OnDeviceSpeech"),
            ],
            path: "Sources/ChatModeTypes"),
        .testTarget(
            name: "ChatModeTypesTests",
            dependencies: [
                "ChatModeTypes",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
            ],
            path: "Tests/ChatModeTypesTests",
            exclude: ["MessageDateFormatting/FormattingGolden.txt"]),
    ]
)
