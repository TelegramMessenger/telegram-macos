// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "CommunityUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "CommunityUI", targets: ["CommunityUI"]),
    ],
    dependencies: [
        .package(name: "FeatureNavigation", path: "../FeatureNavigation"),
        .package(name: "FilePanelHooks", path: "../FilePanelHooks"),
        .package(name: "PeerAvatarHooks", path: "../PeerAvatarHooks"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ],
    targets: [
        .target(
            name: "CommunityUI",
            dependencies: [
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                .product(name: "FilePanelHooks", package: "FilePanelHooks"),
                .product(name: "PeerAvatarHooks", package: "PeerAvatarHooks"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/CommunityUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "CommunityUITests",
            dependencies: [
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                "CommunityUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
            ]),
    ]
)
