// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "TelegramMediaUtils",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramMediaUtils", targets: ["TelegramMediaUtils"]),
    ],
    dependencies: [
        .package(name: "DocumentXPC", path: "../DocumentXPC"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "TGGifConverter", path: "../TGGifConverter"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "LockdownMode", path: "../LockdownMode"),
        .package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
    ],
    targets: [
        .target(
            name: "TelegramMediaUtils",
            dependencies: [
                .product(name: "DocumentXPC", package: "DocumentXPC"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer", condition: nil),
                .product(name: "TelegramMedia", package: "TelegramMedia", condition: nil),
                .product(name: "TGGifConverterXPC", package: "TGGifConverter", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "LockdownMode", package: "LockdownMode", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/TelegramMediaUtils",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "TelegramMediaUtilsTests",
            dependencies: [
                "TelegramMediaUtils",
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramMedia", package: "TelegramMedia"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "ImageDecodeXPC", package: "ImageDecodeXPC"),
                .product(name: "ImageDecodeServer", package: "ImageDecodeXPC"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Tests/TelegramMediaUtilsTests"),
    ]
)
