// swift-tools-version:5.9

import PackageDescription
import Foundation

let benchSettings: [SwiftSetting] = ProcessInfo.processInfo.environment["LOOM_BENCH"] == "1" ? [.define("LOOM_BENCH")] : []

let deps: [(String, String)] = [
    ("DocumentXPC", "../DocumentXPC"),
    ("SharedCore", "../SharedCore"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("InputDataUI", "../InputDataUI"),
    ("AlertsUI", "../AlertsUI"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("LocalAgent", "../LocalAgent"),
    ("LockdownMode", "../LockdownMode"),
    ("LocalAnimations", "../LocalAnimations"),
    ("AvatarUI", "../AvatarUI"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("DiceCache", "../DiceCache"),
    ("NeuralActivityUI", "../NeuralActivityUI"),
    ("LoomWidgets", "../LoomWidgets"),
    ("HTMLBubbles", "../HTMLBubbles"),
]

let package = Package(
    name: "AIAssistantUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AIAssistantUI", targets: ["AIAssistantUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "AIAssistantUI",
            dependencies: [
                .product(name: "LoomAssetClient", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/AIAssistantUI",
            exclude: ["Loom"], resources: [.copy("Resources/DictatorLogo.png")],
            swiftSettings: benchSettings, plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "AIAssistantUITests",
            dependencies: [
                "AIAssistantUI",
                .product(name: "LocalAgent", package: "LocalAgent"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
            ],
            path: "Tests/AIAssistantUITests")
    ]
)
