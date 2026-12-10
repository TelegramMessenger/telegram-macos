// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("LockdownDialogs", "../LockdownDialogs"),
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("HiddenChatHooks", "../HiddenChatHooks"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("AppAnalytics", "../AppAnalytics"),
]

let package = Package(
    name: "InactiveChannelsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InactiveChannelsUI", targets: ["InactiveChannelsUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "InactiveChannelsUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram")
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/InactiveChannelsUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "InactiveChannelsUITests",
            dependencies: [
                "InactiveChannelsUI",
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
            ]),
    ]
)
