// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "MediaSenderTypes",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MediaSenderTypes", targets: ["MediaSenderTypes"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "AudioRecording", path: "../AudioRecording"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
    ],
    targets: [
        .target(
            name: "MediaSenderTypes",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "AudioRecording", package: "AudioRecording"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
            ],
            path: "Sources/MediaSenderTypes"),
    ]
)
