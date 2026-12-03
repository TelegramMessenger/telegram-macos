// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("StarsUI", "../StarsUI"),
    ("CubeUI", "../CubeUI"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("InlineStickers", "../InlineStickers"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("InputDataUI", "../InputDataUI"),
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
        .package(name: "Loom", path: "../Loom"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "GiftCraftingUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/GiftCraftingUI"),
    ]
)
