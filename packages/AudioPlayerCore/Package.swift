// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("MessageMedia", "../MessageMedia"),
    ("SoundEffects", "../SoundEffects"),
    ("MediaPlayerCore", "../MediaPlayerCore"),
    ("ChatModeTypes", "../ChatModeTypes"),
]

let package = Package(
    name: "AudioPlayerCore",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AudioPlayerCore", targets: ["AudioPlayerCore"]),
    ],
    dependencies: [
        .package(name: "ChunkMediaPlayer", path: "../ChunkMediaPlayer"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "AudioPlayerCore",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/AudioPlayerCore"),
        .testTarget(
            name: "AudioPlayerCoreTests",
            dependencies: [
                "AudioPlayerCore",
                .product(name: "MediaPlayerCore", package: "MediaPlayerCore"),
                .product(name: "ChunkMediaPlayer", package: "ChunkMediaPlayer"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer"),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/AudioPlayerCoreTests"),
    ]
)
