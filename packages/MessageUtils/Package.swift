// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "MessageUtils",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MessageDateFormatting", targets: ["MessageDateFormatting"]),
        .library(name: "MessageUtils", targets: ["MessageUtils"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "MessageMedia", path: "../MessageMedia"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
    ],
    targets: [
        .target(
            name: "MessageDateFormatting",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LocalizedDateFormatting", package: "TelegramUtils"),
            ]),
        .testTarget(
            name: "MessageDateFormattingTests",
            dependencies: [
                "MessageDateFormatting",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
            ]),
        .target(
            name: "MessageUtils",
            dependencies: [
                "MessageDateFormatting",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "MessageMedia", package: "MessageMedia", condition: nil),
                .product(name: "ChatModeTypes", package: "ChatModeTypes", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
            ],
            path: "Sources/MessageUtils"),
    ]
)
