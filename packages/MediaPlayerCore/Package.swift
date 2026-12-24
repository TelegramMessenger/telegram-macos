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
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
        .package(name: "Loom", path: "../Loom"),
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
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomCore", package: "Loom", condition: .when(platforms: [.linux, .windows, .android])),
            ],
            path: "Sources/MediaPlayerCore"),
        .testTarget(
            name: "MediaPlayerCoreTests",
            dependencies: [
                "MediaPlayerCore",
                "MediaPlayerAudio",
                .product(name: "PlatformMac", package: "PlatformMac"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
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
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
        .package(name: "Loom", path: "../Loom"),
    ],
    targets: audio + [
        .target(
            name: "MediaPlayerVideo",
            dependencies: [
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
            ],
            path: "Sources/MediaPlayerCore",
            sources: ["PortableSampleVideoLayer.swift"]),
        .testTarget(name: "MediaPlayerVideoTests", dependencies: ["MediaPlayerVideo", .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "LoomUI", package: "Loom"),
                                                                  .product(name: "LoomCore", package: "Loom"), .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC")]),
    ]
)
}
