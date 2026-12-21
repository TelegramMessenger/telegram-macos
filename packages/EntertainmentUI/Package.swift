// swift-tools-version:5.9

import PackageDescription
import Foundation

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("LottiePlayer", "../LottiePlayer"),
    ("TelegramMedia", "../TelegramMedia"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("ChatModeTypes", "../ChatModeTypes"),
]

let package = Package(
    name: "EntertainmentUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "EntertainmentUI", targets: ["EntertainmentUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "EntertainmentUI",
            dependencies: [
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/EntertainmentUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "EntertainmentUITests",
            dependencies: [
                "EntertainmentUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
            ]),
    ]
)
