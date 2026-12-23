// swift-tools-version:5.9

import PackageDescription

let audio: [Target] = [
    .target(
        name: "MediaPlayerAudio",
        dependencies: [.product(name: "PlatformServices", package: "PlatformServices")],
        path: "Sources/MediaPlayerAudio"),
    .testTarget(
        name: "MediaPlayerAudioTests",
        dependencies: ["MediaPlayerAudio", .product(name: "PlatformServices", package: "PlatformServices")]),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if !portableOnly {
package = Package(
    name: "MediaPlayerCore",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MediaPlayerCore", targets: ["MediaPlayerCore"]),
        .library(name: "MediaPlayerAudio", targets: ["MediaPlayerAudio"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ],
    targets: audio + [
        .target(
            name: "MediaPlayerCore",
            dependencies: [
                "MediaPlayerAudio",
                .product(name: "PlatformServices", package: "PlatformServices"),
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
                "MediaPlayerAudio",
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer"),
            ]),
    ]
)
} else {
package = Package(
    name: "MediaPlayerCore",
    products: [
        .library(name: "MediaPlayerAudio", targets: ["MediaPlayerAudio"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ],
    targets: audio
)
}
