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
let packages: [Package.Dependency] = [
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
    .package(name: "TelegramTheme", path: "../TelegramTheme"),
    .package(name: "TelegramUtils", path: "../TelegramUtils"),
]
let parts: [Target] = [
    .target(name: "InlineResultRules", dependencies: [.product(name: "SharedCore", package: "SharedCore")], path: "InlineResultRules"),
    .testTarget(name: "InlineResultRulesTests", dependencies: ["InlineResultRules", .product(name: "SharedCore", package: "SharedCore")]),
    .target(name: "VideoTrimming", dependencies: ["VideoTrimCore", .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SharedCore", package: "SharedCore")] + loom, path: "VideoTrimming"),
    .testTarget(name: "VideoTrimmingTests", dependencies: ["VideoTrimming", .product(name: "PlatformMac", package: "PlatformMac"), .product(name: "SharedCore", package: "SharedCore")] + loom),
]
let media: [Target.Dependency] = [
    "GIFTiming", "InlineResultRules", "VideoTrimCore", "WallpaperCacheCore",
    "AudioFeatureExtraction",
    "VideoTrimming",
    .product(name: "ApiCredentials", package: "ApiCredentials"),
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
    .product(name: "TelegramTheme", package: "TelegramTheme"),
    .product(name: "TelegramUtils", package: "TelegramUtils"),
]
let mediaTests: [Target.Dependency] = [
    "TelegramMedia",
    .product(name: "ImageDecodeServer", package: "ImageDecodeXPC"),
    .product(name: "LockdownMode", package: "LockdownMode"),
    .product(name: "MediaDecodeServer", package: "MediaDecodeXPC"),
    .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
    .product(name: "MediaPlayerCore", package: "MediaPlayerCore"),
    .product(name: "PlatformServices", package: "PlatformServices"),
    .product(name: "SharedCore", package: "SharedCore"),
    .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
    .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformMac", package: "PlatformMac"),
]
package = Package(
    name: "TelegramMedia",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramMedia", targets: ["TelegramMedia"]),
        .library(name: "ProfileMusicAnalysis", targets: ["ProfileMusicAnalysis"]),
    ],
    dependencies: packages,
    targets: loopTargets + parts + [
        .target(
            name: "TelegramMedia",
            dependencies: media,
            path: "Sources"),
        .testTarget(
            name: "TelegramMediaTests",
            dependencies: mediaTests,
            path: "Tests/TelegramMediaTests"),
    ]
)
} else {
let platform: Target.Dependency = .product(name: "PlatformServices", package: "PlatformServices")
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let engineModules: [Target.Dependency] = ["Postbox", "TelegramCore"].map { .product(name: $0, package: "TelegramEngine") }
let signals: Target.Dependency = .product(name: "SwiftSignalKit", package: "TelegramEngine")
let decoding: Target.Dependency = .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC")
let packages: [Package.Dependency] = engine.isEmpty ? [.package(name: "PlatformServices", path: "../PlatformServices")] : [
    .package(name: "PlatformServices", path: "../PlatformServices"),
    .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
    .package(name: "Strings", path: "../Strings"),
    .package(name: "Loom", path: "../Loom"),
    .package(name: "TelegramEngine", path: engine),
]
let controls: [Target] = [
    .target(name: "MediaPlaybackControls", dependencies: [platform],
            path: "Sources/AudioPlayerCore",
            exclude: ["AudioItem.swift", "AudioPlayback.swift", "AudioPlayerAdapter.swift", "AudioPlayerController.swift", "AudioPlaylist.swift", "PeerMediaMusicArtwork.swift"],
            sources: ["MediaPlaybackControlCenter.swift"], swiftSettings: [.define("LOOM_PORTABLE")]),
    .testTarget(name: "MediaPlaybackControlsTests", dependencies: ["MediaPlaybackControls", platform],
                path: "Tests/TelegramMediaTests/AudioPlayerCore",
                exclude: ["AudioMetadataAndArtworkTests.swift", "ChunkPlayerIntegrationTests.swift"],
                sources: ["MediaPlaybackControlCenterTests.swift"], swiftSettings: [.define("LOOM_PORTABLE")]),
]
let results: [Target.Dependency] = engineModules + [.product(name: "IdentifiedEquatable", package: "Strings")]
let resultTests: [Target.Dependency] = engineModules + ["InlineResultRules"]
let trimming: [Target.Dependency] = loom + ["VideoTrimCore", platform, signals]
let trimmingTests: [Target.Dependency] = loom + ["VideoTrimming", signals]
let gif: [Target.Dependency] = loom + ["GIFTiming", platform, signals, decoding]
let gifTests: [Target.Dependency] = loom + ["GIFPlayback", platform, decoding]
let parts: [Target] = engine.isEmpty ? [] : [
    .target(name: "InlineResultRules", dependencies: results, path: "InlineResultRules"),
    .testTarget(name: "InlineResultRulesTests", dependencies: resultTests),
    .target(name: "VideoTrimming", dependencies: trimming, path: "VideoTrimming"),
    .testTarget(name: "VideoTrimmingTests", dependencies: trimmingTests),
    .target(name: "GIFPlayback", dependencies: gif, path: "Sources/GIFPlayer", exclude: ["GIFPlayerView.swift"], swiftSettings: [.define("LOOM_PORTABLE")]),
    .testTarget(name: "GIFPlaybackTests", dependencies: gifTests, path: "Tests/TelegramMediaTests/GIFPlayer", swiftSettings: [.define("LOOM_PORTABLE")]),
]
package = Package(
    name: "TelegramMedia",
    products: [
        .library(name: "GIFTiming", targets: ["GIFTiming"]),
        .library(name: "ProfileMusicAnalysis", targets: ["ProfileMusicAnalysis"]),
        .library(name: "VideoTrimCore", targets: ["VideoTrimCore"]),
        .library(name: "MediaPlaybackControls", targets: ["MediaPlaybackControls"]),
    ],
    dependencies: packages,
    targets: loopTargets + controls + parts)
}
