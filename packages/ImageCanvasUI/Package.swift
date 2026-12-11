// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "ImageCanvasUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ImageCanvasUI", targets: ["ImageCanvasUI"]),
    ],
    dependencies: [
        .package(name: "FFMpegBinding", path: "../../submodules/telegram-ios/submodules/FFMpegBinding"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
        .package(name: "VideoTrimming", path: "../VideoTrimming"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "MediaBoxAsset", path: "../MediaBoxAsset"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TextRecognizing", path: "../TextRecognizing"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ],
    targets: [
        .target(
            name: "ImageCanvasUI",
            dependencies: [
                .product(name: "FFMpegBinding", package: "FFMpegBinding", condition: nil),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages", condition: nil),
                .product(name: "VideoTrimming", package: "VideoTrimming"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "MediaBoxAsset", package: "MediaBoxAsset"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TextRecognizing", package: "TextRecognizing", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/ImageCanvasUI",
            exclude: ["Loom"], resources: [.process("Resources/Assets.xcassets")], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "ImageCanvasUITests",
            dependencies: [
                "ImageCanvasUI",
                .product(name: "VideoTrimming", package: "VideoTrimming"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ]),
    ]
)
