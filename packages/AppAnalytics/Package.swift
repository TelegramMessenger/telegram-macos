// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "AppAnalytics",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AppAnalytics", targets: ["AppAnalytics"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"), .package(name: "LoomAppKit", path: "../LoomAppKit"), .package(name: "Loom", path: "../Loom"),
    ],
    targets: [
        .target(
            name: "AppAnalytics",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"), .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomAppKit", package: "LoomAppKit"),
            ],
            path: "Sources/AppAnalytics"),
        .testTarget(
            name: "AppAnalyticsTests",
            dependencies: [
                "AppAnalytics",
                .product(name: "SharedCore", package: "SharedCore"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ],
            path: "Tests/AppAnalyticsTests"),
    ]
)
