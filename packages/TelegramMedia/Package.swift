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

let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false
let macPackages: [Package.Dependency] = portableOnly ? [] : [
    .package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC"),
    .package(name: "PlatformMac", path: "../PlatformMac"),
]
let macMedia: [Target.Dependency] = portableOnly ? [] : [
    .product(name: "AssetBytes", package: "PlatformMac", condition: .when(platforms: [.macOS])),
]

let media: Target = .target(
    name: "TelegramMedia",
    dependencies: [
        "GIFTiming", "InlineResultRules", "VideoTrimCore", "WallpaperCacheCore", "HLSStreaming",
        "AudioFeatureExtraction",
        "VideoTrimming",
        .product(name: "ApiCredentials", package: "ApiCredentials"),
        .product(name: "DocumentXPC", package: "DocumentXPC"),
        .product(name: "FeatureNavigation", package: "FeatureNavigation"),
        .product(name: "InputDataUI", package: "InputDataUI"),
        .product(name: "LockdownDialogs", package: "LockdownMode"),
        .product(name: "LockdownMode", package: "LockdownMode"),
        .product(name: "LoomCore", package: "Loom"),
        .product(name: "LoomUI", package: "Loom"),
        .product(name: "LottiePlayer", package: "LottiePlayer"),
        .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
        .product(name: "MediaPlayerCore", package: "MediaPlayerCore"),
        .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "SharedCore", package: "SharedCore"),
        .product(name: "TelegramContext", package: "TelegramContext"),
        .product(name: "TelegramHelpers", package: "TelegramHelpers"),
        .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
        .product(name: "TelegramTheme", package: "TelegramTheme"),
        .product(name: "TelegramUtils", package: "TelegramUtils"),
    ] + macMedia,
    path: "Sources")
let mediaPackages: [Package.Dependency] = [
    .package(name: "ApiCredentials", path: "../ApiCredentials"),
    .package(name: "DocumentXPC", path: "../DocumentXPC"),
    .package(name: "FeatureNavigation", path: "../FeatureNavigation"),
    .package(name: "HLSPlayback", path: "../HLSPlayback"),
    .package(name: "InputDataUI", path: "../InputDataUI"),
    .package(name: "LockdownMode", path: "../LockdownMode"),
    .package(name: "Loom", path: "../Loom"),
    .package(name: "LottiePlayer", path: "../LottiePlayer"),
    .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
    .package(name: "MediaPlayerCore", path: "../MediaPlayerCore"),
    .package(name: "PlatformServices", path: "../PlatformServices"),
    .package(name: "SharedCore", path: "../SharedCore"),
    .package(name: "TelegramContext", path: "../TelegramContext"),
    .package(name: "TelegramHelpers", path: "../TelegramHelpers"),
    .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
    .package(name: "TelegramTheme", path: "../TelegramTheme"),
    .package(name: "TelegramUtils", path: "../TelegramUtils"),
]

let inlineRules: [Target.Dependency] = [.product(name: "SharedCore", package: "SharedCore")] + loom
let package: Package
if !portableOnly {
package = Package(
    name: "TelegramMedia",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramMedia", targets: ["TelegramMedia"]),
        .library(name: "ProfileMusicAnalysis", targets: ["ProfileMusicAnalysis"]),
    ],
    dependencies: mediaPackages + macPackages,
    targets: loopTargets + [
        .target(name: "InlineResultRules", dependencies: inlineRules, path: "InlineResultRules"),
        .testTarget(name: "InlineResultRulesTests", dependencies: ["InlineResultRules", .product(name: "SharedCore", package: "SharedCore")]),
        .target(name: "VideoTrimming", dependencies: ["VideoTrimCore", .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SharedCore", package: "SharedCore")] + loom, path: "VideoTrimming"),
        .testTarget(name: "VideoTrimmingTests", dependencies: ["VideoTrimming", .product(name: "PlatformMac", package: "PlatformMac"), .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SharedCore", package: "SharedCore")] + loom),
        .target(name: "HLSStreaming", dependencies: [.product(name: "HLSPlayback", package: "HLSPlayback"), .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SharedCore", package: "SharedCore")], path: "HLSStreaming"),
        .testTarget(name: "HLSStreamingTests", dependencies: ["HLSStreaming", .product(name: "HLSPlayback", package: "HLSPlayback"), .product(name: "SharedCore", package: "SharedCore")]),
        media,
        .testTarget(
            name: "TelegramMediaTests",
            dependencies: [
                "TelegramMedia", .product(name: "AccountTestSupport", package: "TelegramContext"),
                .product(name: "ImageDecodeServer", package: "ImageDecodeXPC"),
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "MediaDecodeServer", package: "MediaDecodeXPC"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                .product(name: "MediaPlayerCore", package: "MediaPlayerCore"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "PlatformTestSupport", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformMac", package: "PlatformMac"),
            ],
            path: "Tests/TelegramMediaTests",
            exclude: ["AudioPlayerCore/WindowsPlaybackOwnerTests.swift", "TelegramMediaUtils/VideoFileScrubberTests.swift"]),
    ]
)
} else {
let platform: Target.Dependency = .product(name: "PlatformServices", package: "PlatformServices")
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let engineModules: [Target.Dependency] = ["Postbox", "TelegramCore", "SwiftSignalKit", "RangeSet"].map { .product(name: $0, package: "TelegramEngine") }
let signals: Target.Dependency = .product(name: "SwiftSignalKit", package: "TelegramEngine")
let portableTargets: [Target] = [
    .target(name: "MediaPlaybackControls", dependencies: [platform],
            path: "Sources/AudioPlayerCore",
            exclude: ["AudioItem.swift", "AudioPlayback.swift", "AudioPlayerAdapter.swift", "AudioPlayerController.swift", "AudioPlaylist.swift", "PeerMediaMusicArtwork.swift"],
            sources: ["MediaPlaybackControlCenter.swift"], swiftSettings: [.define("MEDIA_CONTROLS_ONLY")]),
    .testTarget(name: "MediaPlaybackControlsTests", dependencies: ["MediaPlaybackControls", platform, .product(name: "PlatformTestSupport", package: "PlatformServices"), .product(name: "PlatformWindows", package: "PlatformServices")],
                path: "Tests/TelegramMediaTests/AudioPlayerCore",
                exclude: ["AudioMetadataAndArtworkTests.swift", "ChunkPlayerIntegrationTests.swift"],
                sources: ["MediaPlaybackControlCenterTests.swift", "WindowsPlaybackOwnerTests.swift"], swiftSettings: [.define("MEDIA_CONTROLS_ONLY")]),
]
let resultRules: [Target.Dependency] = engineModules + [.product(name: "IdentifiedEquatable", package: "Strings")]
let trimming: [Target.Dependency] = [signals, .product(name: "Colors", package: "Strings")] + loom
let streaming: [Target.Dependency] = [.byName(name: "HLSPlayback")] + engineModules
let engineTargets: [Target] = [
    .target(name: "InlineResultRules", dependencies: resultRules + loom, path: "InlineResultRules"),
    .testTarget(name: "InlineResultRulesTests", dependencies: ["InlineResultRules"] + engineModules),
    .target(name: "VideoTrimming", dependencies: ["VideoTrimCore", platform] + trimming, path: "VideoTrimming"),
    .testTarget(name: "VideoTrimmingTests", dependencies: ["VideoTrimming", platform] + trimming),
    .target(name: "HLSStreaming", dependencies: ["InAppSettings"] + streaming, path: "HLSStreaming"),
    .testTarget(name: "HLSStreamingTests", dependencies: ["HLSStreaming"] + streaming),
]
let macTests = [
    "AudioPlayerCore/ChunkPlayerIntegrationTests.swift", "AudioPlayerCore/WindowsPlaybackOwnerTests.swift", "ChunkMediaPlayer/VideoSeekTests.swift",
    "MediaTestSupport.swift", "PixelBufferTestBytes.swift", "TGGifConverter", "TelegramMediaUtils/MediaBoxAssetTests.swift", "TelegramMediaUtils/WallpaperEightBitTests.swift",
]
let mediaTargets: [Target] = [media, .testTarget(
    name: "TelegramMediaTests",
    dependencies: ["TelegramMedia", .product(name: "AccountTestSupport", package: "TelegramContext"), .product(name: "PlatformTestSupport", package: "PlatformServices")] + ["LockdownMode", "MediaDecodeXPC", "MediaPlayerCore", "PlatformServices", "SharedCore", "TelegramMediaImages", "TelegramTheme"].map { .product(name: $0, package: $0) } + loom,
    path: "Tests/TelegramMediaTests",
    exclude: macTests)]
package = Package(
    name: "TelegramMedia",
    products: [
        .library(name: "GIFTiming", targets: ["GIFTiming"]),
        .library(name: "ProfileMusicAnalysis", targets: ["ProfileMusicAnalysis"]),
        .library(name: "VideoTrimCore", targets: ["VideoTrimCore"]),
    ] + (hasEngine ? [.library(name: "TelegramMedia", targets: ["TelegramMedia"])] : [.library(name: "MediaPlaybackControls", targets: ["MediaPlaybackControls"])]),
    dependencies: hasEngine
        ? mediaPackages + [.package(name: "Strings", path: "../Strings"), .package(name: "TelegramEngine", path: engine), .package(name: "InAppSettings", path: "../InAppSettings")]
        : [.package(name: "PlatformServices", path: "../PlatformServices")],
    targets: loopTargets + (hasEngine ? engineTargets + mediaTargets : portableTargets))
}
