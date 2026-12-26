// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("LoomTelegramAPI", "../LoomTelegramAPI"),
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("ChatModeTypes", "../ChatModeTypes"),
]

let package = Package(
    name: "StatisticsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "StatisticsUI", targets: ["StatisticsUI"]),
    ],
    dependencies: [
        .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "StatisticsUI",
            dependencies: [
                .product(name: "PeerDisplayName", package: "TelegramUtils"),
                .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/StatisticsUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "StatisticsUITests",
            dependencies: [
                "StatisticsUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
            ]),
    ]
)
