// swift-tools-version:5.9

import PackageDescription

#if os(Windows)
let linux: [Target.Dependency] = []
let linuxOnly = ["LinuxSoundServerTests.swift"]
#else
let linux: [Target.Dependency] = [.product(name: "PlatformLinux", package: "PlatformServices")]
let linuxOnly: [String] = []
#endif

let audio: [Target] = [
    .target(
        name: "MediaPlayerAudio",
        dependencies: [.product(name: "PlatformServices", package: "PlatformServices"), .product(name: "TelegramRust", package: "TelegramRust")],
        path: "Sources/MediaPlayerAudio"),
    .testTarget(
        name: "MediaPlayerAudioTests",
        dependencies: ["MediaPlayerAudio"] + ["PlatformServices", "PlatformWindows"].map { .product(name: $0, package: "PlatformServices") } + linux,
        exclude: linuxOnly),
]

#if os(macOS)
let isPortable = Context.environment["LOOM_PORTABLE"] == "1"
let portableOnly = isPortable && (Context.environment["TELEGRAM_ENGINE"] ?? "").isEmpty
let platform: [Package.Dependency] = [.package(name: "PlatformMac", path: "../PlatformMac")]
let native: [Target.Dependency] = [.product(name: "PlatformMac", package: "PlatformMac", condition: .when(platforms: [.macOS]))]
let nativeTests: [String] = []
let nativeExclusions = isPortable ? [] : ["Portable"]
let portableDependencies: [Target.Dependency] = isPortable ? [.product(name: "LoomApp", package: "Loom")] : []
#else
let portableOnly = (Context.environment["TELEGRAM_ENGINE"] ?? "").isEmpty
let platform: [Package.Dependency] = []
let native: [Target.Dependency] = []
let nativeTests = ["MediaPlayerAudioRendererTests.swift", "MediaPlayerSurfaceTests.swift", "NativeTypesSupport.swift"]
let nativeExclusions: [String] = []
let portableDependencies: [Target.Dependency] = [.product(name: "LoomApp", package: "Loom")]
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
        .package(name: "TelegramRust", path: "../TelegramRust"),
        .package(name: "SharedCore", path: "../SharedCore"), .package(name: "TelegramContext", path: "../TelegramContext"),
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
                .product(name: "TelegramRust", package: "TelegramRust"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                .product(name: "LoomUI", package: "Loom"),
            ] + portableDependencies,
            path: "Sources/MediaPlayerCore",
            exclude: nativeExclusions),
        .testTarget(
            name: "MediaPlayerCoreTests",
            dependencies: [
                "MediaPlayerCore",
                "MediaPlayerAudio", .product(name: "AccountTestSupport", package: "TelegramContext"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "TelegramRust", package: "TelegramRust"),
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
        .package(name: "TelegramRust", path: "../TelegramRust"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
        .package(name: "Loom", path: "../Loom"),
    ],
    targets: audio + [
        .target(
            name: "MediaPlayerVideo",
            dependencies: [
                "MediaPlayerAudio",
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomApp", package: "Loom"),
            ],
            path: "Sources/MediaPlayerCore/Portable"),
        .testTarget(name: "MediaPlayerVideoTests", dependencies: ["MediaPlayerVideo", .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "LoomUI", package: "Loom"),
                                                                  .product(name: "LoomApp", package: "Loom"), .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC")]),
    ]
)
}
