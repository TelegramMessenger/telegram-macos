// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "WindowsServices",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "WindowsServices", targets: ["WindowsServices"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "PlatformIsolation", path: "../PlatformIsolation"),
    ],
    targets: [
        .target(name: "WindowsServices", dependencies: [
            .product(name: "IsolatedProcess", package: "PlatformIsolation"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "PlatformWindows", package: "PlatformServices"),
        ]),
        .testTarget(name: "WindowsServicesTests", dependencies: [
            "WindowsServices",
            .product(name: "IsolatedProcess", package: "PlatformIsolation"),
            .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "PlatformTestSupport", package: "PlatformServices", condition: .when(platforms: [.windows])),
            .product(name: "PlatformWindows", package: "PlatformServices"),
        ]),
    ]
)
