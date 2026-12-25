// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
let platform: [Package.Dependency] = [.package(name: "PlatformMac", path: "../PlatformMac")]
let native: [Target.Dependency] = [
    .product(name: "MacPixels", package: "PlatformMac", condition: .when(platforms: [.macOS])),
    .product(name: "MacVideoPixels", package: "PlatformMac", condition: .when(platforms: [.macOS])),
]
let windowTests: [Target.Dependency] = []
let portableTests = ["LottieLoomLayerTests.swift"]
#else
let portableOnly = (Context.environment["TELEGRAM_ENGINE"] ?? "").isEmpty
let platform: [Package.Dependency] = [.package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC")]
let native: [Target.Dependency] = [.product(name: "ImageDecodeXPC", package: "ImageDecodeXPC")]
let windowTests: [Target.Dependency] = ["LoomCompiler", "LoomCore", "LoomNavigation", "LoomUI"].map { .product(name: $0, package: "Loom") }
let portableTests: [String] = []
#endif

let package = Package(
    name: "LottiePlayer",
    platforms: [.macOS(.v10_13)],
    products: portableOnly ? [] : [
        .library(name: "LottiePlayer", targets: ["LottiePlayer"]),
    ],
    dependencies: portableOnly ? [] : [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(path: "../ApiCredentials"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
        .package(name: "Loom", path: "../Loom"), .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "TelegramXPC", path: "../TelegramXPC"),
    ] + platform,
    targets: [
        .target(name: "LottieFrameStorage"),
        .testTarget(name: "LottieFrameStorageTests", dependencies: ["LottieFrameStorage"]),
    ] + (portableOnly ? [] : [
        .target(
            name: "LottiePlayer",
            dependencies: [
                "LottieFrameStorage",
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "ApiCredentials", package: "ApiCredentials"),
                .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                .product(name: "LottieRenderXPC", package: "TelegramXPC"),
            ] + native,
            path: "Sources/LottiePlayer"),
        .testTarget(
            name: "LottiePlayerTests",
            dependencies: [
                "LottiePlayer",
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
            ] + windowTests,
            path: "Tests/LottiePlayerTests",
            exclude: portableTests),
    ])
)
