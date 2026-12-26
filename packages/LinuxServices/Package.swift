// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "LinuxServices",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LinuxServices", targets: ["LinuxServices"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "PlatformIsolation", path: "../PlatformIsolation"),
    ],
    targets: [
        .target(name: "LinuxServices", dependencies: [
            .product(name: "IsolatedProcess", package: "PlatformIsolation"),
            .product(name: "PlatformLinux", package: "PlatformServices"),
            .product(name: "PlatformServices", package: "PlatformServices"),
        ]),
        .testTarget(name: "LinuxServicesTests", dependencies: [
            "LinuxServices",
            .product(name: "IsolatedProcess", package: "PlatformIsolation"),
            .product(name: "PlatformLinux", package: "PlatformServices"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "PlatformTestSupport", package: "PlatformServices"),
        ]),
    ]
)
