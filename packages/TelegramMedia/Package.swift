// swift-tools-version:5.9

import PackageDescription

let loopTargets: [Target] = [
    .target(name: "GIFTiming", path: "GIFTiming"),
    .target(name: "VideoTrimCore", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")], path: "VideoTrimCore"),
    .testTarget(name: "VideoTrimCoreTests", dependencies: ["VideoTrimCore"]),
    .target(name: "WallpaperCacheCore", path: "WallpaperCacheCore"),
    .testTarget(name: "WallpaperCacheCoreTests", dependencies: ["WallpaperCacheCore"]),
    .testTarget(name: "GIFTimingTests", dependencies: ["GIFTiming"]),
    .target(name: "AudioFeatureExtraction", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")], path: "AudioFeatureExtraction"),
    .target(name: "ProfileMusicAnalysis", dependencies: ["AudioFeatureExtraction", .product(name: "TelegramRust", package: "TelegramRust")], path: "ProfileMusicAnalysis"),
    .testTarget(name: "AudioFeatureExtractionTests", dependencies: ["AudioFeatureExtraction"]),
]

let loom: [Target.Dependency] = [.product(name: "LoomApp", package: "Loom"), .product(name: "LoomUI", package: "Loom")]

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
let hostMedia: [Target.Dependency] = portableOnly ? [.product(name: "LoomSignalBridge", package: "SharedCore")] : [
    .product(name: "AssetBytes", package: "PlatformMac", condition: .when(platforms: [.macOS])),
]

let media: Target = .target(
    name: "TelegramMedia",
    dependencies: [
        "GIFTiming", "InlineResultRules", "VideoTrimCore", "WallpaperCacheCore", "HLSStreaming",
        "AudioFeatureExtraction",
        "VideoTrimming",
        .product(name: "ChatPermissions", package: "ChatModeTypes"), .product(name: "LockdownDialogs", package: "LockdownMode"),
        .product(name: "MessageTypes", package: "ChatModeTypes"),
        .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
        .product(name: "LoomUI", package: "Loom"),
    ] + ["ApiCredentials", "DocumentXPC", "FeatureNavigation", "InputDataUI", "LockdownMode", "LottiePlayer", "MediaDecodeXPC", "MediaPlayerCore", "PlatformServices", "SharedCore", "TelegramContext", "TelegramHelpers", "TelegramMediaImages", "TelegramTheme", "TelegramUtils"].map { .product(name: $0, package: $0) } + hostMedia,
    path: "Sources")
let mediaPackages: [Package.Dependency] = ["ApiCredentials", "ChatModeTypes", "DocumentXPC", "FeatureNavigation", "HLSPlayback", "InputDataUI", "LockdownMode", "Loom", "LottiePlayer", "MediaDecodeXPC", "MediaPlayerCore", "PlatformServices", "SharedCore", "TelegramContext", "TelegramHelpers", "TelegramMediaImages", "TelegramRust", "TelegramTheme", "TelegramUtils"].map { .package(name: $0, path: "../" + $0) }

let inlineRules: [Target.Dependency] = [.product(name: "SharedCore", package: "SharedCore")]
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
        .target(name: "VideoTrimming", dependencies: ["VideoTrimCore", .product(name: "LoomCore", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SharedCore", package: "SharedCore")] + loom, path: "VideoTrimming"),
        .testTarget(name: "VideoTrimmingTests", dependencies: ["VideoTrimming", .product(name: "PlatformMac", package: "PlatformMac"), .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SharedCore", package: "SharedCore")] + loom),
        .target(name: "HLSStreaming", dependencies: [.product(name: "HLSPlayback", package: "HLSPlayback"), .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SharedCore", package: "SharedCore")], path: "HLSStreaming"),
        .testTarget(name: "HLSStreamingTests", dependencies: ["HLSStreaming", .product(name: "HLSPlayback", package: "HLSPlayback"), .product(name: "AccountTestSupport", package: "TelegramContext"), .product(name: "SharedCore", package: "SharedCore")]),
        media,
        .testTarget(
            name: "TelegramMediaTests",
            dependencies: [
                "TelegramMedia", .product(name: "AccountTestSupport", package: "TelegramContext"), .product(name: "PlatformTestSupport", package: "PlatformServices"), .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "ImageDecodeServer", package: "ImageDecodeXPC"),
                .product(name: "MediaDecodeServer", package: "MediaDecodeXPC"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "LoomApp", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformMac", package: "PlatformMac"),
            ] + ["LockdownMode", "MediaDecodeXPC", "MediaPlayerCore", "PlatformServices", "SharedCore", "TelegramMediaImages"].map { .product(name: $0, package: $0) },
            path: "Tests/TelegramMediaTests",
            exclude: ["AudioPlayerCore/WindowsPlaybackOwnerTests.swift", "TelegramMediaUtils/VideoFileScrubberTests.swift"]),
    ]
)
} else {
let platform: Target.Dependency = .product(name: "PlatformServices", package: "PlatformServices")
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let engineModules: [Target.Dependency] = ["TelegramCore", "SwiftSignalKit", "RangeSet"].map { .product(name: $0, package: "TelegramEngine") }
let signals: Target.Dependency = .product(name: "SwiftSignalKit", package: "TelegramEngine")
let portableTargets: [Target] = [
    .target(name: "MediaPlaybackControls", dependencies: [platform],
            path: "Sources/AudioPlayerCore",
            exclude: ["AudioItem.swift", "AudioPlayback.swift", "AudioPlayerAdapter.swift", "AudioPlayerController.swift", "AudioPlaylist.swift", "PeerMediaMusicArtwork.swift"],
            sources: ["MediaPlaybackControlCenter.swift"], swiftSettings: [.define("MEDIA_CONTROLS_ONLY")]),
    .testTarget(name: "MediaPlaybackControlsTests", dependencies: ["MediaPlaybackControls", platform, .product(name: "PlatformWindows", package: "PlatformServices"), .product(name: "PlatformTestSupport", package: "PlatformServices")],
                path: "Tests/TelegramMediaTests/AudioPlayerCore",
                exclude: ["AudioMetadataAndArtworkTests.swift", "ChunkPlayerIntegrationTests.swift"],
                sources: ["MediaPlaybackControlCenterTests.swift", "WindowsPlaybackOwnerTests.swift"], swiftSettings: [.define("MEDIA_CONTROLS_ONLY")]),
]
let resultRules: [Target.Dependency] = engineModules + [.product(name: "IdentifiedEquatable", package: "Strings")]
let trimming: [Target.Dependency] = [signals, .product(name: "Colors", package: "Strings")] + loom
let streaming: [Target.Dependency] = [.byName(name: "HLSPlayback")] + engineModules
let engineTargets: [Target] = [
    .target(name: "InlineResultRules", dependencies: resultRules, path: "InlineResultRules"),
    .testTarget(name: "InlineResultRulesTests", dependencies: ["InlineResultRules"] + engineModules),
    .target(name: "VideoTrimming", dependencies: ["VideoTrimCore", .product(name: "LoomCore", package: "Loom"), platform] + trimming, path: "VideoTrimming"),
    .testTarget(name: "VideoTrimmingTests", dependencies: ["VideoTrimming", platform] + trimming),
    .target(name: "HLSStreaming", dependencies: ["InAppSettings", platform] + streaming, path: "HLSStreaming"),
    .testTarget(name: "HLSStreamingTests", dependencies: ["HLSStreaming", .product(name: "AccountTestSupport", package: "TelegramContext")] + streaming),
]
let macTests = [
    "AudioPlayerCore/ChunkPlayerIntegrationTests.swift", "AudioPlayerCore/WindowsPlaybackOwnerTests.swift", "ChunkMediaPlayer/VideoSeekTests.swift",
    "MediaTestSupport.swift", "PixelBufferTestBytes.swift", "TGGifConverter", "TelegramMediaUtils/MediaBoxAssetTests.swift", "TelegramMediaUtils/WallpaperEightBitTests.swift",
]
let mediaTargets: [Target] = [media, .testTarget(
    name: "TelegramMediaTests",
    dependencies: ["TelegramMedia", .product(name: "AccountTestSupport", package: "TelegramContext"), .product(name: "PlatformTestSupport", package: "PlatformServices")] + ["InputDataUI", "LockdownMode", "MediaDecodeXPC", "MediaPlayerCore", "PlatformServices", "SharedCore", "TelegramMediaImages", "TelegramTheme"].map { .product(name: $0, package: $0) } + loom,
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
        : [.package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramRust", path: "../TelegramRust")],
    targets: loopTargets + (hasEngine ? engineTargets + mediaTargets : portableTargets))
}
