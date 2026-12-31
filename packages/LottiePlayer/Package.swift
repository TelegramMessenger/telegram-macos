// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let isPortable = Context.environment["LOOM_PORTABLE"] == "1"
#else
let isPortable = true
#endif
let portableOnly = isPortable && (Context.environment["TELEGRAM_ENGINE"] ?? "").isEmpty
let platform: [Package.Dependency] = isPortable ? [.package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC")] : [.package(name: "PlatformMac", path: "../PlatformMac")]
let windowTests: [Target.Dependency] = isPortable ? ["LoomApp", "LoomCompiler", "LoomCore", "LoomNavigation", "LoomUI"].map { .product(name: $0, package: "Loom") } : []
let portableTests = isPortable ? [] : ["LottieLoomLayerTests.swift"]
let native: [Target.Dependency] = isPortable ? [.product(name: "ImageDecodeXPC", package: "ImageDecodeXPC")] : ["MacPixels", "MacVideoPixels"].map { .product(name: $0, package: "PlatformMac", condition: .when(platforms: [.macOS])) }

let package = Package(
    name: "LottiePlayer",
    platforms: [.macOS(.v10_13)],
    products: portableOnly ? [] : [
        .library(name: "LottiePlayer", targets: ["LottiePlayer"]),
    ],
    dependencies: [.package(name: "TelegramRust", path: "../TelegramRust")] + (portableOnly ? [] : [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(path: "../ApiCredentials"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
        .package(name: "Loom", path: "../Loom"), .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "TelegramXPC", path: "../TelegramXPC"),
    ] + platform),
    targets: [
        .target(name: "LottieFrameStorage", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
        .testTarget(name: "LottieFrameStorageTests", dependencies: ["LottieFrameStorage"]),
    ] + (portableOnly ? [] : [
        .target(
            name: "LottiePlayer",
            dependencies: [
                "LottieFrameStorage",
                .product(name: "TelegramRust", package: "TelegramRust"),
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "ApiCredentials", package: "ApiCredentials"),
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                .product(name: "LottieRenderCore", package: "TelegramXPC"), .product(name: "LottieRenderXPC", package: "TelegramXPC"),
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
