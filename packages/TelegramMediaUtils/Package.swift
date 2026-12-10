// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "TelegramMediaUtils",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramMediaUtils", targets: ["TelegramMediaUtils"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(path: "../ApiCredentials"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
        .package(name: "MediaFetchPolicy", path: "../MediaFetchPolicy"),
        .package(name: "MediaFileSaving", path: "../MediaFileSaving"),
        .package(name: "GIFContainer", path: "../GIFContainer"),
        .package(name: "StickerPreview", path: "../StickerPreview"),
        .package(name: "WallpaperMedia", path: "../WallpaperMedia"),
        .package(name: "LockdownChatAuth", path: "../LockdownChatAuth"),
        .package(name: "MediaSenderTypes", path: "../MediaSenderTypes"),
        .package(name: "LottieRenderHooks", path: "../LottieRenderHooks"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "MediaBoxAsset", path: "../MediaBoxAsset"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "LockdownMode", path: "../LockdownMode"),
        .package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC"),
    ],
    targets: [
        .target(
            name: "TelegramMediaUtils",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "ApiCredentials", package: "ApiCredentials"),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
                .product(name: "MediaFetchPolicy", package: "MediaFetchPolicy"),
                .product(name: "MediaFileSaving", package: "MediaFileSaving"),
                .product(name: "GIFContainer", package: "GIFContainer"),
                .product(name: "StickerPreview", package: "StickerPreview"),
                .product(name: "WallpaperMedia", package: "WallpaperMedia"),
                .product(name: "LockdownChatAuth", package: "LockdownChatAuth"),
                .product(name: "MediaSenderTypes", package: "MediaSenderTypes"),
                .product(name: "LottieRenderHooks", package: "LottieRenderHooks"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "MediaBoxAsset", package: "MediaBoxAsset"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "LockdownMode", package: "LockdownMode", condition: nil),
            ],
            path: "Sources/TelegramMediaUtils"),
        .testTarget(
            name: "TelegramMediaUtilsTests",
            dependencies: [
                "TelegramMediaUtils",
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
                .product(name: "MediaFetchPolicy", package: "MediaFetchPolicy"),
                .product(name: "WallpaperMedia", package: "WallpaperMedia"),
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "ImageDecodeXPC", package: "ImageDecodeXPC"),
                .product(name: "ImageDecodeServer", package: "ImageDecodeXPC"),
            ],
            path: "Tests/TelegramMediaUtilsTests"),
    ]
)
