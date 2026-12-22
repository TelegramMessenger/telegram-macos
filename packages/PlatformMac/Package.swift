// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "PlatformMac",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PlatformMac", targets: ["PlatformMac", "PlatformLoom"]),
        .library(name: "IsolatedXPC", targets: ["IsolatedXPC"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformIsolation", path: "../PlatformIsolation"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ],
    targets: [
        .target(name: "MacKeyboardLayout"),
        .target(name: "PlatformMacSystem"),
        .target(
            name: "IsolatedXPC",
            dependencies: [.product(name: "PlatformServices", package: "PlatformServices")],
            linkerSettings: [.linkedFramework("Security")]),
        .target(
            name: "PlatformMac",
            dependencies: [
                "IsolatedXPC",
                "PlatformMacSystem",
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
            name: "IsolatedXPCTests",
            dependencies: [
                "IsolatedXPC",
                .product(name: "IsolatedServiceChecks", package: "PlatformIsolation"),
                .product(name: "PlatformServices", package: "PlatformServices"),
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
