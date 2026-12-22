// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("AppAnalytics", "../AppAnalytics"),
]

let package = Package(
    name: "PeerMediaUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PeerMediaUI", targets: ["PeerMediaUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "PeerMediaUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PeerMediaUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "PeerMediaUITests",
            dependencies: [
                "PeerMediaUI",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
                .product(name: "ChatHistoryModel", package: "ChatHistoryModel", condition: nil),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
            ],
            path: "Tests/PeerMediaUITests"),
    ]
)
