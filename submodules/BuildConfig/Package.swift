// swift-tools-version:5.5

import PackageDescription

#if os(macOS)
let oracles = ["CryptoUtils", "MurMurHash32"]
let macTests: [String] = []
#else
let oracles: [String] = []
let macTests = ["AppEncryptionParametersTests.swift"]
#endif

let package = Package(
    name: "BuildConfig",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "BuildConfig", targets: ["BuildConfig"]),
    ],
    dependencies: [.package(name: "BoundedInflate", path: "../../packages/BoundedInflate")] + oracles.map { .package(name: $0, path: "../telegram-ios/submodules/" + $0) },
    targets: [
        .target(name: "BuildConfig", dependencies: [.product(name: "ContentDigest", package: "BoundedInflate")], path: "Sources"),
        .testTarget(name: "BuildConfigTests", dependencies: ["BuildConfig"] + oracles.map { .product(name: $0, package: $0) }, path: "Tests", exclude: macTests),
    ]
)
