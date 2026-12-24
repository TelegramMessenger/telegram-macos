// swift-tools-version:5.9

import PackageDescription

let loopTargets: [Target] = [
    .target(name: "GIFTiming", path: "GIFTiming"),
    .target(name: "VideoTrimCore", path: "VideoTrimCore"),
    .testTarget(name: "VideoTrimCoreTests", dependencies: ["VideoTrimCore"]),
    .target(name: "WallpaperCacheCore", path: "WallpaperCacheCore"),
    .testTarget(name: "WallpaperCacheCoreTests", dependencies: ["WallpaperCacheCore"]),
    .testTarget(name: "GIFTimingTests", dependencies: ["GIFTiming"]),
]

let loom: [Target.Dependency] = [.product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom")]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if !portableOnly {
package = Package(
    name: "TelegramMedia",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramMedia", targets: ["TelegramMedia"]),
        .library(name: "ProfileMusicAnalysis", targets: ["ProfileMusicAnalysis"]),
    ],
    dependencies: [
        .package(name: "ApiCredentials", path: "../ApiCredentials"),
        .package(name: "OnDeviceSpeech", path: "../OnDeviceSpeech"),
        .package(name: "HLSPlayback", path: "../HLSPlayback"),
        .package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC"),
        .package(name: "LockdownMode", path: "../LockdownMode"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
        .package(name: "MediaPlayerCore", path: "../MediaPlayerCore"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ],
    targets: loopTargets + [
        .target(name: "AudioFeatureExtraction", path: "AudioFeatureExtraction"),
        .target(name: "ProfileMusicAnalysis", dependencies: ["AudioFeatureExtraction"], path: "ProfileMusicAnalysis"),
        .target(name: "VideoTrimming", dependencies: ["VideoTrimCore", .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SharedCore", package: "SharedCore")] + loom, path: "VideoTrimming"),
        .testTarget(name: "VideoTrimmingTests", dependencies: ["VideoTrimming", .product(name: "PlatformMac", package: "PlatformMac"), .product(name: "SharedCore", package: "SharedCore")] + loom),
        .target(
            name: "InAppVideoServices",
            dependencies: [],
            path: "ObjC/InAppVideoServices",
            publicHeadersPath: "PublicHeaders/InAppVideoServices",
            cxxSettings: [
                .headerSearchPath("PublicHeaders/InAppVideoServices"),
                .headerSearchPath("Sources/youtube"),
                .headerSearchPath("Sources/vimeo"),
            ]),
        .target(
            name: "TGVideoCameraMovie",
            dependencies: [],
            path: "ObjC/TGVideoCameraMovie",
            publicHeadersPath: "PublicHeaders/TGVideoCameraMovie",
            cSettings: [
                .headerSearchPath("PublicHeaders/TGVideoCameraMovie"),
            ]),
        .target(
            name: "TGGifConverter",
            path: "ObjC/TGGifConverter",
            publicHeadersPath: ".",
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
            ]),
        .target(
            name: "TelegramMedia",
            dependencies: [
                "GIFTiming", "VideoTrimCore", "WallpaperCacheCore",
                "AudioFeatureExtraction",
                "InAppVideoServices",
                "TGGifConverter",
                "TGVideoCameraMovie",
                "VideoTrimming",
                .product(name: "ApiCredentials", package: "ApiCredentials"),
                .product(name: "AssetBytes", package: "PlatformMac"),
                .product(name: "OnDeviceSpeech", package: "OnDeviceSpeech"),
                .product(name: "HLSPlayback", package: "HLSPlayback"),
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                .product(name: "MediaPlayerCore", package: "MediaPlayerCore"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ],
            path: "Sources"),
        .testTarget(
            name: "TelegramMediaTests",
            dependencies: [
                "TelegramMedia",
                .product(name: "ImageDecodeServer", package: "ImageDecodeXPC"),
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "MediaDecodeServer", package: "MediaDecodeXPC"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                .product(name: "MediaPlayerCore", package: "MediaPlayerCore"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ],
            path: "Tests/TelegramMediaTests"),
    ]
)
} else {
let platform: Target.Dependency = .product(name: "PlatformServices", package: "PlatformServices")
package = Package(
    name: "TelegramMedia",
    products: [
        .library(name: "GIFTiming", targets: ["GIFTiming"]),
        .library(name: "VideoTrimCore", targets: ["VideoTrimCore"]),
        .library(name: "MediaPlaybackControls", targets: ["MediaPlaybackControls"]),
    ],
    dependencies: [.package(name: "PlatformServices", path: "../PlatformServices")],
    targets: loopTargets + [
        .target(name: "MediaPlaybackControls", dependencies: [platform],
                path: "Sources/AudioPlayerCore",
                exclude: ["AudioItem.swift", "AudioPlayback.swift", "AudioPlayerAdapter.swift", "AudioPlayerController.swift", "AudioPlaylist.swift", "PeerMediaMusicArtwork.swift"],
                sources: ["MediaPlaybackControlCenter.swift"], swiftSettings: [.define("LOOM_PORTABLE")]),
        .testTarget(name: "MediaPlaybackControlsTests", dependencies: ["MediaPlaybackControls", platform],
                    path: "Tests/TelegramMediaTests/AudioPlayerCore",
                    exclude: ["AudioMetadataAndArtworkTests.swift", "ChunkPlayerIntegrationTests.swift"],
                    sources: ["MediaPlaybackControlCenterTests.swift"], swiftSettings: [.define("LOOM_PORTABLE")]),
    ]
)
if let engine = Context.environment["TELEGRAM_ENGINE"], !engine.isEmpty {
    let signals: Target.Dependency = .product(name: "SwiftSignalKit", package: "TelegramEngine")
    package.dependencies += [.package(name: "Loom", path: "../Loom"), .package(name: "TelegramEngine", path: engine)]
    package.targets += [
        .target(name: "VideoTrimming", dependencies: ["VideoTrimCore", platform, signals] + loom, path: "VideoTrimming"),
        .testTarget(name: "VideoTrimmingTests", dependencies: ["VideoTrimming", signals] + loom),
    ]
}
}
