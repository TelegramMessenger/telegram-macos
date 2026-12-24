// swift-tools-version:5.9

import PackageDescription
import Foundation

let deps: [(String, String)] = [
    ("TelegramUtils", "../TelegramUtils"),
    ("LottiePlayer", "../LottiePlayer"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
]

let package = Package(
    name: "InlineStickerLayer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InlineStickerLayer", targets: ["InlineStickerLayer"]),
        .library(name: "InlineStickersShare", targets: ["InlineStickersShare"]),
        .library(name: "InlineText", targets: ["InlineText"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "InputView", path: "../InputView"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "InlineStickersShare",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/InlineStickersShare",
            swiftSettings: [.define("SHARE")]),
        .target(
            name: "InlineText",
            dependencies: [
                .product(name: "ChatInputText", package: "InputView"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
                .product(name: "LottiePlayer", package: "LottiePlayer"), .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "TelegramUtils", package: "TelegramUtils"),
            ]),
        .target(
            name: "InlineStickerLayer",
            dependencies: [
                "InlineText",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "ChatInputText", package: "InputView"), .product(name: "PlatformServices", package: "PlatformServices"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/InlineStickerLayer",
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "InlineStickerLayerTests",
            dependencies: [
                "InlineStickerLayer",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "SharedCore", package: "SharedCore"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Tests/InlineStickerLayerTests"),
    ]
)
