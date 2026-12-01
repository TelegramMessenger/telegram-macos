// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("StarsUI", "../StarsUI"),
    ("CubeUI", "../CubeUI"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("GeneralRows", "../GeneralRows"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("LokiRng", "../../submodules/telegram-ios/submodules/Utils/LokiRng"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("UniqueGiftBackground", "../UniqueGiftBackground"),
]

let package = Package(
    name: "GiftCraftingUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "GiftCraftingUI", targets: ["GiftCraftingUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "GiftCraftingUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/GiftCraftingUI"),
    ]
)
