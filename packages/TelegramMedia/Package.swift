// swift-tools-version:5.9

import PackageDescription

let loopTargets: [Target] = [
    .target(name: "GIFTiming", path: "GIFTiming"),
    .target(name: "VideoTrimCore", path: "VideoTrimCore"),
    .testTarget(name: "VideoTrimCoreTests", dependencies: ["VideoTrimCore"]),
    .target(name: "WallpaperCacheCore", path: "WallpaperCacheCore"),
    .testTarget(name: "WallpaperCacheCoreTests", dependencies: ["WallpaperCacheCore"]),
    .testTarget(name: "GIFTimingTests", dependencies: ["GIFTiming"]),
    .target(name: "AudioFeatureExtraction", path: "AudioFeatureExtraction"),
    .target(name: "ProfileMusicAnalysis", dependencies: ["AudioFeatureExtraction"], path: "ProfileMusicAnalysis"),
    .testTarget(name: "AudioFeatureExtractionTests", dependencies: ["AudioFeatureExtraction"]),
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
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
    ],
    targets: loopTargets + [
        .target(name: "InlineResultRules", dependencies: [.product(name: "SharedCore", package: "SharedCore")], path: "InlineResultRules"),
        .testTarget(name: "InlineResultRulesTests", dependencies: ["InlineResultRules", .product(name: "SharedCore", package: "SharedCore")]),
        .target(name: "VideoTrimming", dependencies: ["VideoTrimCore", .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SharedCore", package: "SharedCore")] + loom, path: "VideoTrimming"),
        .testTarget(name: "VideoTrimmingTests", dependencies: ["VideoTrimming", .product(name: "PlatformMac", package: "PlatformMac"), .product(name: "SharedCore", package: "SharedCore")] + loom),
        .target(
            name: "TelegramMedia",
            dependencies: [
                "GIFTiming", "InlineResultRules", "VideoTrimCore", "WallpaperCacheCore",
                "AudioFeatureExtraction",
                "VideoTrimming",
                .product(name: "ApiCredentials", package: "ApiCredentials"),
                .product(name: "AssetBytes", package: "PlatformMac", condition: .when(platforms: [.macOS])),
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
                .product(name: "TelegramUtils", package: "TelegramUtils"),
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
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformMac", package: "PlatformMac"),
            ],
            path: "Tests/TelegramMediaTests"),
    ]
)
} else {
let platform: Target.Dependency = .product(name: "PlatformServices", package: "PlatformServices")
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let engineModules: [Target.Dependency] = ["Postbox", "TelegramCore"].map { .product(name: $0, package: "TelegramEngine") }
let signals: Target.Dependency = .product(name: "SwiftSignalKit", package: "TelegramEngine")
package = Package(
    name: "TelegramMedia",
    products: [
        .library(name: "GIFTiming", targets: ["GIFTiming"]),
        .library(name: "ProfileMusicAnalysis", targets: ["ProfileMusicAnalysis"]),
        .library(name: "VideoTrimCore", targets: ["VideoTrimCore"]),
        .library(name: "MediaPlaybackControls", targets: ["MediaPlaybackControls"]),
    ],
    dependencies: [.package(name: "PlatformServices", path: "../PlatformServices")]
        + (engine.isEmpty ? [] : [.package(name: "Strings", path: "../Strings"), .package(name: "Loom", path: "../Loom"), .package(name: "TelegramEngine", path: engine)]),
    targets: loopTargets + [
        .target(name: "MediaPlaybackControls", dependencies: [platform],
                path: "Sources/AudioPlayerCore",
                exclude: ["AudioItem.swift", "AudioPlayback.swift", "AudioPlayerAdapter.swift", "AudioPlayerController.swift", "AudioPlaylist.swift", "PeerMediaMusicArtwork.swift"],
                sources: ["MediaPlaybackControlCenter.swift"], swiftSettings: [.define("LOOM_PORTABLE")]),
        .testTarget(name: "MediaPlaybackControlsTests", dependencies: ["MediaPlaybackControls", platform, .product(name: "PlatformWindows", package: "PlatformServices")],
                    path: "Tests/TelegramMediaTests/AudioPlayerCore",
                    exclude: ["AudioMetadataAndArtworkTests.swift", "ChunkPlayerIntegrationTests.swift"],
                    sources: ["MediaPlaybackControlCenterTests.swift", "WindowsPlaybackOwnerTests.swift"], swiftSettings: [.define("LOOM_PORTABLE")]),
    ] + (engine.isEmpty ? [] : [
        .target(name: "InlineResultRules", dependencies: engineModules + [.product(name: "IdentifiedEquatable", package: "Strings")], path: "InlineResultRules"),
        .testTarget(name: "InlineResultRulesTests", dependencies: ["InlineResultRules"] + engineModules),
        .target(name: "VideoTrimming", dependencies: ["VideoTrimCore", platform, signals] + loom, path: "VideoTrimming"),
        .testTarget(name: "VideoTrimmingTests", dependencies: ["VideoTrimming", signals] + loom),
    ]))
}
