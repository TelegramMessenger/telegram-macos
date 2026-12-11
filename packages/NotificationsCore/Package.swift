// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "NotificationsCore",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "NotificationsCore", targets: ["NotificationsCore"]),
    ],
    dependencies: [
        .package(path: "../ChatModeTypes"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(path: "../ApiCredentials"),
        .package(name: "HiddenChats", path: "../HiddenChats"),
        .package(name: "MessageTextUtils", path: "../MessageTextUtils"),
        .package(name: "MessageUtils", path: "../MessageUtils"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
    ],
    targets: [
        .target(
            name: "NotificationsCore",
            dependencies: [
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "ApiCredentials", package: "ApiCredentials"),
                .product(name: "HiddenChats", package: "HiddenChats"),
                .product(name: "MessageTextUtils", package: "MessageTextUtils"),
                .product(name: "MessageUtils", package: "MessageUtils"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
            ]),
        .testTarget(
            name: "NotificationsCoreTests",
            dependencies: [
                "NotificationsCore",
                .product(name: "SharedCore", package: "SharedCore"),
            ]),
    ]
)
