// swift-tools-version:5.9

import PackageDescription

let frameStorage: [Target] = [
    .target(name: "LottieFrameStorage"),
    .testTarget(name: "LottieFrameStorageTests", dependencies: ["LottieFrameStorage"]),
]

#if os(macOS)
let package = Package(
    name: "LottiePlayer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LottiePlayer", targets: ["LottiePlayer"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(path: "../ApiCredentials"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
    ],
    targets: frameStorage + [
        .target(
            name: "LottiePlayer",
            dependencies: [
                "LottieFrameStorage",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "ApiCredentials", package: "ApiCredentials"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer", condition: nil),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
            ],
            path: "Sources/LottiePlayer"),
        .testTarget(
            name: "LottiePlayerTests",
            dependencies: [
                "LottiePlayer",
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Tests/LottiePlayerTests"),
    ]
)
#else
let package = Package(name: "LottiePlayer", targets: frameStorage)
#endif
