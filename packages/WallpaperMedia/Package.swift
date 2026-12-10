// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "WallpaperMedia",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "WallpaperMedia", targets: ["WallpaperMedia"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "ApiCredentials", path: "../ApiCredentials"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
    ],
    targets: [
        .target(
            name: "WallpaperMedia",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "ApiCredentials", package: "ApiCredentials"),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
            ],
            path: "Sources/WallpaperMedia"),
    ]
)
