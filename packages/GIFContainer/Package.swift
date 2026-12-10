// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "GIFContainer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "GIFContainer", targets: ["GIFContainer"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "SoftwareVideoPlayer", path: "../SoftwareVideoPlayer"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
    ],
    targets: [
        .target(
            name: "GIFContainer",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "SoftwareVideoPlayer", package: "SoftwareVideoPlayer"),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
            ],
            path: "Sources/GIFContainer"),
    ]
)
