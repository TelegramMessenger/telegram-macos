// swift-tools-version:5.9

import PackageDescription

let frameStorage: [Target] = [
    .target(name: "LottieFrameStorage"),
    .testTarget(name: "LottieFrameStorageTests", dependencies: ["LottieFrameStorage"]),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if !portableOnly {
package = Package(
    name: "LottiePlayer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LottiePlayer", targets: ["LottiePlayer"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(path: "../ApiCredentials"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
        .package(name: "Loom", path: "../Loom"), .package(name: "PlatformServices", path: "../PlatformServices"),
    ],
    targets: frameStorage + [
        .target(
            name: "LottiePlayer",
            dependencies: [
                "LottieFrameStorage",
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "ApiCredentials", package: "ApiCredentials"),
                .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "MacPixels", package: "PlatformMac", condition: .when(platforms: [.macOS])),
                .product(name: "MacVideoPixels", package: "PlatformMac", condition: .when(platforms: [.macOS])),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
            ],
            path: "Sources/LottiePlayer"),
        .testTarget(
            name: "LottiePlayerTests",
            dependencies: [
                "LottiePlayer",
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Tests/LottiePlayerTests"),
    ]
)
} else {
package = Package(name: "LottiePlayer", targets: frameStorage)
}
