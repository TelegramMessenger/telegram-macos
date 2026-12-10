// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "LockdownChatAuth",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LockdownChatAuth", targets: ["LockdownChatAuth"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LockdownMode", path: "../LockdownMode"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
    ],
    targets: [
        .target(
            name: "LockdownChatAuth",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
            ],
            path: "Sources/LockdownChatAuth"),
    ]
)
