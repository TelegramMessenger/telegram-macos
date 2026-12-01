// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("SharedCore", "../SharedCore"),
    ("InlineStickers", "../InlineStickers"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("LokiRng", "../../submodules/telegram-ios/submodules/Utils/LokiRng"),
]

let package = Package(
    name: "InlineStickerLayer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InlineStickerLayer", targets: ["InlineStickerLayer"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "InlineStickerLayer",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/InlineStickerLayer"),
    ]
)
