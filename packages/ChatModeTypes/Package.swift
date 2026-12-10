// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "ChatModeTypes",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatPermissions", targets: ["ChatPermissions"]),
        .library(name: "ChatModeTypes", targets: ["ChatModeTypes"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "TelegramLinks", path: "../TelegramLinks"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
    ],
    targets: [
        .target(
            name: "ChatPermissions",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LocalizedDateFormatting", package: "TelegramUtils"),
                .product(name: "RepliesPeerIds", package: "TelegramUtils"),
            ]),
        .target(
            name: "ChatModeTypes",
            dependencies: [
                "ChatPermissions",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "TelegramLinks", package: "TelegramLinks", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
            ],
            path: "Sources/ChatModeTypes"),
    ]
)
