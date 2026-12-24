// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let presentation: [SwiftSetting] = portableOnly ? [.define("LOOM_PORTABLE")] : []

let package = Package(
    name: "NeuralActivityViews",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "NeuralActivityViews", targets: ["NeuralActivityViews"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ] + (portableOnly ? [] : [.package(name: "PlatformMac", path: "../PlatformMac")]),
    targets: [
        .target(
            name: "NeuralActivityMotion",
            swiftSettings: [
                .unsafeFlags(["-O"], .when(configuration: .debug)),
            ]),
        .testTarget(name: "NeuralActivityMotionTests", dependencies: ["NeuralActivityMotion"]),
        .target(
            name: "NeuralActivityViews",
            dependencies: [
                "NeuralActivityMotion",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ] + (portableOnly ? [] : [.product(name: "PlatformMac", package: "PlatformMac")]),
            swiftSettings: presentation + [
                .unsafeFlags(["-O"], .when(configuration: .debug)),
            ]),
        .testTarget(
            name: "NeuralActivityViewsTests",
            dependencies: [
                "NeuralActivityViews",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            swiftSettings: presentation),
    ]
)
