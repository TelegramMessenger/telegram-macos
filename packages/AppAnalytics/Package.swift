// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "AppAnalytics",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AppAnalytics", targets: ["AppAnalytics"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "AppAnalytics",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LoomCore", package: "Loom", condition: .when(platforms: [.macOS])), .product(name: "LoomUI", package: "Loom", condition: .when(platforms: [.macOS])), .product(name: "PlatformServices", package: "PlatformServices", condition: .when(platforms: [.macOS])),
            ],
            path: "Sources/AppAnalytics"),
        .testTarget(
            name: "AppAnalyticsTests",
            dependencies: [
                "AppAnalytics",
                .product(name: "SharedCore", package: "SharedCore"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Tests/AppAnalyticsTests"),
    ]
)
