// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "MediaRecorderUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MediaRecorderUI", targets: ["MediaRecorderUI"]),
    ],
    dependencies: [
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "MediaRecorder", path: "../MediaRecorder"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "GIFPlayer", path: "../GIFPlayer"),
        .package(name: "MediaSenderTypes", path: "../MediaSenderTypes"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
    ],
    targets: [
        .target(
            name: "MediaRecorderUI",
            dependencies: [
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "MediaRecorder", package: "MediaRecorder"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "GIFPlayer", package: "GIFPlayer"),
                .product(name: "MediaSenderTypes", package: "MediaSenderTypes"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
            ],
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    ]
)
