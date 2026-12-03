// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("InputDataUI", "../InputDataUI"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("LocalAnimations", "../LocalAnimations"),
    ("StatisticsUI", "../StatisticsUI"),
    ("StarsUI", "../StarsUI"),
    ("ChatModeTypes", "../ChatModeTypes"),
]

let package = Package(
    name: "MonetizationUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MonetizationUI", targets: ["MonetizationUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "MonetizationUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/MonetizationUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "MonetizationUITests",
            dependencies: [
                "MonetizationUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ]),
    ]
)
