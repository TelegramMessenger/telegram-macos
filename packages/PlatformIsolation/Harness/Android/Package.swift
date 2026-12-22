// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "IsolatedAndroidHarness",
    products: [
        .library(name: "IsolatedFixtureHelper", type: .dynamic, targets: ["IsolatedAndroidChecks"]),
    ],
    dependencies: [
        .package(name: "PlatformIsolation", path: "../.."),
        .package(name: "PlatformServices", path: "../../../PlatformServices"),
    ],
    targets: [
        .target(name: "IsolatedAndroidChecks", dependencies: [
            .product(name: "IsolatedProcess", package: "PlatformIsolation"),
            .product(name: "IsolatedServiceChecks", package: "PlatformIsolation"),
            .product(name: "PlatformServices", package: "PlatformServices"),
        ]),
    ]
)
