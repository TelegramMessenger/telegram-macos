// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("AlertsUI", "../AlertsUI"),
    ("TelegramMedia", "../TelegramMedia"),
    ("InlineStickers", "../InlineStickers"),
    ("SceneEffects", "../SceneEffects"),
    ("EntertainmentUI", "../EntertainmentUI"),
    ("ChatListUI", "../ChatListUI"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
]

let package = Package(
    name: "ForumSettingsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ForumSettingsUI", targets: ["ForumSettingsUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "ForumSettingsUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/ForumSettingsUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    ]
)
