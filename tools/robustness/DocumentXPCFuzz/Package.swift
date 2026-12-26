// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "DocumentFuzz",
    platforms: [.macOS(.v12)],
    dependencies: [
        .package(name: "DocumentXPC", path: "../../../packages/DocumentXPC"),
        .package(name: "FuzzDriver", path: "../FuzzDriver"),
        .package(name: "PlatformMac", path: "../../../packages/PlatformMac"),
        .package(name: "PlatformServices", path: "../../../packages/PlatformServices"),
    ],
    targets: [
        .executableTarget(name: "DocumentFuzz", dependencies: [
            .product(name: "DocumentXPC", package: "DocumentXPC"),
            .product(name: "DocumentServer", package: "DocumentXPC"),
            .product(name: "FuzzDriver", package: "FuzzDriver"),
            .product(name: "IsolatedBulk", package: "PlatformMac"),
            .product(name: "MacPixels", package: "PlatformMac"),
            .product(name: "PlatformServices", package: "PlatformServices"),
        ]),
    ]
)
