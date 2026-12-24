// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "MediaPlayerCore",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MediaPlayerCore", targets: ["MediaPlayerCore"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
    ],
    targets: [
        .target(
            name: "MediaPlayerCore",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer"), .product(name: "LoomAppKit", package: "LoomAppKit"),
                .product(name: "MacMedia", package: "PlatformMac"),
            ],
            path: "Sources/MediaPlayerCore"),
        .testTarget(
            name: "MediaPlayerCoreTests",
            dependencies: [
                "MediaPlayerCore",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer"),
            ]),
    ]
)
