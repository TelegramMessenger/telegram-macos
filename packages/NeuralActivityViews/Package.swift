// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "NeuralActivityViews",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "NeuralActivityViews", targets: ["NeuralActivityViews"]),
    ],
    dependencies: [
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ],
    targets: [
        .target(
            name: "NeuralActivityViews",
            dependencies: [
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
    ]
)
