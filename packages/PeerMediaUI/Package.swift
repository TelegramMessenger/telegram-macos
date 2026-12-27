// swift-tools-version:5.9

import PackageDescription

let pagingModules: [Target.Dependency] = [.product(name: "SharedCore", package: "SharedCore")]

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("ChatCore", "../ChatCore"),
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
        .library(name: "PeerMediaPaging", targets: ["PeerMediaPaging"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(name: "PeerMediaPaging", dependencies: pagingModules),
        .testTarget(name: "PeerMediaPagingTests", dependencies: ["PeerMediaPaging"] + pagingModules),
        .target(name: "SharedMediaRows", dependencies: ["SharedCore", .product(name: "MessageTypes", package: "ChatModeTypes"), .product(name: "LoomCore", package: "Loom"), "TelegramRust"]),
        .testTarget(name: "SharedMediaRowsTests", dependencies: ["SharedMediaRows", "SharedCore", .product(name: "MessageTypes", package: "ChatModeTypes"), .product(name: "LoomCore", package: "Loom")]),
        .target(
            name: "PeerMediaUI",
            dependencies: [
                "PeerMediaPaging", "SharedMediaRows",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"), .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"), .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PeerMediaUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "PeerMediaUITests",
            dependencies: [
                "PeerMediaUI",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
                .product(name: "ChatHistoryModel", package: "ChatHistoryModel", condition: nil),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
            ],
            path: "Tests/PeerMediaUITests"),
    ]
)
