// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "ChunkMediaPlayer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChunkMediaPlayer", targets: ["ChunkMediaPlayer"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
        .package(name: "MediaPlayerCore", path: "../MediaPlayerCore"),
        .package(name: "FFMpegBinding", path: "../../submodules/telegram-ios/submodules/FFMpegBinding"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
    ],
    targets: [
        .target(
            name: "ChunkMediaPlayer",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                .product(name: "MediaPlayerCore", package: "MediaPlayerCore"),
                .product(name: "FFMpegBinding", package: "FFMpegBinding"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer"),
            ],
            path: "Sources/ChunkMediaPlayer"),
    ]
)
