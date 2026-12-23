// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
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
    ],
    targets: [
        .target(
            name: "MediaPlayerCore",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer"), .product(name: "LoomAppKit", package: "LoomAppKit"),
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
#else
let package = Package(
    name: "MediaPlayerCore",
    products: [
        .library(name: "MediaPlayerCore", targets: ["MediaPlayerCore"]),
    ],
    targets: [
        .target(name: "MediaPlayerCore", path: "Sources/MediaPlayerCore",
                exclude: ["IsolatedMediaFrameSource.swift", "LocalMediaFrameSource.swift", "MediaPlaybackStoredState.swift",
                          "MediaPlayer.swift", "MediaPlayerAudioRenderer.swift", "MediaPlayerAudioTap.swift",
                          "MediaPlayerView.swift", "QueueHandoff.swift", "VideoGravity.swift", "VideoPlayerProxy.swift"],
                sources: ["IsolatedMediaFrameBuffer.swift"]),
        .testTarget(name: "FrameBufferTests", dependencies: ["MediaPlayerCore"],
                    path: "Tests/MediaPlayerCoreTests/Buffering")
    ]
)
#endif
