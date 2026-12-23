// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package = Package(
    name: "NeuralActivityViews",
    platforms: [.macOS(.v10_13)],
    products: portableOnly ? [] : [
        .library(name: "NeuralActivityViews", targets: ["NeuralActivityViews"]),
    ],
    dependencies: portableOnly ? [] : [
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ],
    targets: [
        .target(
            name: "NeuralActivityMotion",
            swiftSettings: [
                .unsafeFlags(["-O"], .when(configuration: .debug)),
            ]),
        .testTarget(name: "NeuralActivityMotionTests", dependencies: ["NeuralActivityMotion"]),
    ] + (portableOnly ? [] : [
        .target(
            name: "NeuralActivityViews",
            dependencies: [
                "NeuralActivityMotion",
                .product(name: "PlatformMac", package: "PlatformMac"),
            ],
            path: "Sources/NeuralActivityViews",
            swiftSettings: [
                .unsafeFlags(["-O"], .when(configuration: .debug)),
            ]),
        .testTarget(
            name: "NeuralActivityViewsTests",
            dependencies: [
                "NeuralActivityViews",
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
    ])
)
