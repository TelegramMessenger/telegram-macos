// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("TelegramUtils", "../TelegramUtils"),
    ("LottiePlayer", "../LottiePlayer"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
]

let package = Package(
    name: "InlineStickerLayer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InlineText", targets: ["InlineText"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "InputView", path: "../InputView"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "InlineText",
            dependencies: [
                .product(name: "ChatInputText", package: "InputView"), .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
                .product(name: "LottiePlayer", package: "LottiePlayer"), .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "TelegramUtils", package: "TelegramUtils"),
            ]),
    ]
)
