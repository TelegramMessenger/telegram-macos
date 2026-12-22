// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "PlatformMac",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PlatformMac", targets: ["PlatformMac", "PlatformLoom"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ],
    targets: [
        .target(name: "MacKeyboardLayout"),
        .target(
            name: "PlatformMac",
            dependencies: [
                "MacKeyboardLayout",
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/PlatformMac"),
        .target(
            name: "PlatformLoom",
            dependencies: [
                "PlatformMac",
                .product(name: "LoomGlassHosting", package: "Loom"),
            ]),
        .testTarget(
            name: "PlatformMacTests",
            dependencies: [
                "PlatformLoom",
                "PlatformMac",
                .product(name: "LoomUIShared", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
            ]),
    ]
)
