// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "MediaFileSaving",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MediaFileSaving", targets: ["MediaFileSaving"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LockdownMode", path: "../LockdownMode"),
        .package(name: "MediaFetchPolicy", path: "../MediaFetchPolicy"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
    ],
    targets: [
        .target(
            name: "MediaFileSaving",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "MediaFetchPolicy", package: "MediaFetchPolicy"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
            ],
            path: "Sources/MediaFileSaving"),
    ]
)
