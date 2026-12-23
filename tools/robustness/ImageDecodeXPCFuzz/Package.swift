// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "ImageDecodeFuzz",
    platforms: [.macOS(.v12)],
    dependencies: [
        .package(name: "ImageDecodeXPC", path: "../../../packages/ImageDecodeXPC"),
        .package(name: "PlatformMac", path: "../../../packages/PlatformMac"),
        .package(name: "PlatformServices", path: "../../../packages/PlatformServices"),
        .package(name: "FuzzDriver", path: "../FuzzDriver"),
    ],
    targets: [
        .executableTarget(name: "ImageDecodeFuzz", dependencies: [
            .product(name: "ImageDecodeXPC", package: "ImageDecodeXPC"),
            .product(name: "ImageDecodeServer", package: "ImageDecodeXPC"),
            .product(name: "IsolatedBulk", package: "PlatformMac"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "FuzzDriver", package: "FuzzDriver"),
        ]),
    ]
)
