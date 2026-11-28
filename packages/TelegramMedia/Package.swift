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
        .package(name: "OpusBinding", path: "../../submodules/telegram-ios/submodules/OpusBinding"),
        .package(name: "TelegramVoip", path: "../../submodules/telegram-ios/submodules/TelegramVoip"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "HLSPlayback", path: "../HLSPlayback"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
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
                           .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer", condition: nil),
                           .product(name: "OpusBinding", package: "OpusBinding", condition: nil),
                           .product(name: "TelegramVoip", package: "TelegramVoip", condition: nil),
                           .product(name: "HLSPlayback", package: "HLSPlayback", condition: nil),
                           .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                          ],
            path: "Sources"),
    ]
)
