// swift-tools-version:5.5

import PackageDescription

#if os(macOS)
let oracles = ["CryptoUtils", "MurMurHash32"]
#else
let oracles: [String] = []
#endif

let package = Package(
    name: "BuildConfig",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "BuildConfig", targets: ["BuildConfig"]),
    ],
    dependencies: ["BoundedInflate", "PlatformServices"].map { .package(name: $0, path: "../../packages/" + $0) } + oracles.map { .package(name: $0, path: "../telegram-ios/submodules/" + $0) },
    targets: [
        .target(name: "BuildConfig", dependencies: [.product(name: "ContentDigest", package: "BoundedInflate"), .product(name: "PlatformServices", package: "PlatformServices")], path: "Sources"),
        .testTarget(name: "BuildConfigTests", dependencies: ["BuildConfig", .product(name: "ContentDigest", package: "BoundedInflate")] + oracles.map { .product(name: $0, package: $0) }, path: "Tests"),
    ]
)
