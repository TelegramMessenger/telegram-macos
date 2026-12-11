// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "InstantPageRendering",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InstantPageRendering", targets: ["InstantPageRendering"]),
    ],
    dependencies: [
        .package(name: "AudioPlayerCore", path: "../AudioPlayerCore"),
        .package(name: "CodeHighlightXPC", path: "../CodeHighlightXPC"),
        .package(name: "DocumentXPC", path: "../DocumentXPC"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "MessageTextUtils", path: "../MessageTextUtils"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
    ],
    targets: [
        .target(
            name: "InstantPageRendering",
            dependencies: [
                .product(name: "AudioPlayerCore", package: "AudioPlayerCore"),
                .product(name: "CodeHighlightXPC", package: "CodeHighlightXPC"),
                .product(name: "DocumentXPC", package: "DocumentXPC"),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
            ]),
        .testTarget(
            name: "InstantPageRenderingTests",
            dependencies: [
                "InstantPageRendering",
                .product(name: "MessageTextUtils", package: "MessageTextUtils"),
                .product(name: "SharedCore", package: "SharedCore"),
            ]),
    ]
)
