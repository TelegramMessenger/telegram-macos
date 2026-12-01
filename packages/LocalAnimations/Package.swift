// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "LocalAnimations",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LocalAnimations", targets: ["LocalAnimations"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "EmojiData", path: "../EmojiData"),
    ],
    targets: [
        .target(
            name: "LocalAnimations",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramMedia", package: "TelegramMedia", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "EmojiData", package: "EmojiData", condition: nil),
            ],
            path: "Sources/LocalAnimations",
            resources: [.copy("Resources/remote_animations.json")]),
        .testTarget(
            name: "LocalAnimationsTests",
            dependencies: ["LocalAnimations"],
            path: "Tests/LocalAnimationsTests"),
    ]
)
