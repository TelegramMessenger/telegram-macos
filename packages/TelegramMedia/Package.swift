// swift-tools-version:5.5
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "TelegramMedia",
    platforms: [.macOS(.v10_13)],
    products: [
        // Products define the executables and libraries a package produces, and make them visible to other packages.
        .library(
            name: "TelegramMedia",
            targets: ["TelegramMedia"]),
        .library(name: "ProfileMusicAnalysis", targets: ["ProfileMusicAnalysis"]),
    ],
    dependencies: [
        // Dependencies declare other packages that this package depends on.
        // .package(url: /* package url */, from: "1.0.0"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "AudioRecording", path: "../AudioRecording"),
        .package(name: "GIFPlayer", path: "../GIFPlayer"),
        .package(name: "MediaBoxAsset", path: "../MediaBoxAsset"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "MediaPlayerCore", path: "../MediaPlayerCore"),
        .package(name: "ChunkMediaPlayer", path: "../ChunkMediaPlayer"),
        .package(name: "VideoPreload", path: "../VideoPreload"),
    ],
    targets: [
        // Targets are the basic building blocks of a package. A target can define a module or a test suite.
        // Targets can depend on other targets in this package, and on products in packages this package depends on.
        .target(name: "AudioFeatureExtraction", path: "AudioFeatureExtraction"),
        .target(name: "ProfileMusicAnalysis", dependencies: ["AudioFeatureExtraction"], path: "ProfileMusicAnalysis"),
        .target(
            name: "TelegramMedia",
            dependencies: ["AudioFeatureExtraction",
                           .product(name: "SharedCore", package: "SharedCore"),
                           .product(name: "AudioRecording", package: "AudioRecording"),
                           .product(name: "GIFPlayer", package: "GIFPlayer"),
                           .product(name: "MediaBoxAsset", package: "MediaBoxAsset"),
                           .product(name: "LottiePlayer", package: "LottiePlayer"),
                           .product(name: "MediaPlayerCore", package: "MediaPlayerCore"),
                           .product(name: "ChunkMediaPlayer", package: "ChunkMediaPlayer"),
                           .product(name: "VideoPreload", package: "VideoPreload"),
                          ],
            path: "Sources"),
    ]
)
