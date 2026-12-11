// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "SoftwareVideoPlayer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "SoftwareVideoPlayer", targets: ["SoftwareVideoPlayer"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
    ],
    targets: [
        .target(
            name: "SoftwareVideoPlayer",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer", condition: nil),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
            ],
            path: "Sources/SoftwareVideoPlayer"),
    ]
)
