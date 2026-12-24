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
let platform: [Package.Dependency] = [.package(name: "PlatformMac", path: "../PlatformMac")]
let native: [Target.Dependency] = [.product(name: "PlatformMac", package: "PlatformMac")]
let nativeTests: [String] = []
#else
let portableOnly = (Context.environment["TELEGRAM_ENGINE"] ?? "").isEmpty
let platform: [Package.Dependency] = []
let native: [Target.Dependency] = []
let nativeTests = ["DecodedMediaTrackFrameBufferTests.swift", "MediaPlayerAudioRendererTests.swift", "MediaPlayerSurfaceTests.swift", "NativeTypesSupport.swift"]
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
        .package(name: "Loom", path: "../Loom"),
    ] + platform,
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
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
            ] + native,
            exclude: nativeTests),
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
            sources: ["PortableSampleAudio.swift", "PortableSampleBuffers.swift", "PortableSampleClock.swift", "PortableSampleRequests.swift",
                      "PortableSampleSpeaker.swift", "PortableSampleSynchronizer.swift", "PortableSampleVideoLayer.swift", "PortableSampleVideoQueue.swift"]),
        .testTarget(name: "MediaPlayerVideoTests", dependencies: ["MediaPlayerVideo", .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "LoomUI", package: "Loom"),
                                                                  .product(name: "LoomCore", package: "Loom"), .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC")]),
    ]
)
}
