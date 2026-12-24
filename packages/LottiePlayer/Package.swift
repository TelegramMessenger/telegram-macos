// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
let platform: [Package.Dependency] = [.package(name: "PlatformMac", path: "../PlatformMac")]
let native: [Target.Dependency] = [
    .product(name: "MacPixels", package: "PlatformMac", condition: .when(platforms: [.macOS])),
    .product(name: "MacVideoPixels", package: "PlatformMac", condition: .when(platforms: [.macOS])),
]
#else
let portableOnly = (Context.environment["TELEGRAM_ENGINE"] ?? "").isEmpty
let platform: [Package.Dependency] = [.package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC")]
let native: [Target.Dependency] = [.product(name: "ImageDecodeXPC", package: "ImageDecodeXPC")]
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
            ] + native,
            path: "Sources/LottiePlayer"),
        .testTarget(
            name: "LottiePlayerTests",
            dependencies: [
                "LottiePlayer",
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomNavigation", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Tests/LottiePlayerTests"),
    ])
)

#if !os(macOS)
if !portableOnly {
    package.dependencies += [
        .package(name: "Strings", path: "../Strings"),
        .package(name: "TelegramXPC", path: "../TelegramXPC"),
    ]
    package.products.append(.library(name: "LottieRemoteHooks", targets: ["LottieRemoteHooks"]))
    package.targets.append(.target(
        name: "LottieRemoteHooks",
        dependencies: [
            "LottiePlayer",
            .product(name: "Colors", package: "Strings"),
            .product(name: "LottieRenderXPC", package: "TelegramXPC"),
            .product(name: "PlatformServices", package: "PlatformServices"),
        ],
        path: "Sources/LottieRemoteHooks"))
}
#endif
