// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ImageDecodePortable",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ImageDecodeIsolated", targets: ["ImageDecodeIsolated"]),
        .library(name: "ImageDecodeHelperCore", targets: ["ImageDecodeHelperCore"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
    ],
    targets: [
        .target(name: "ImageDecodeIsolated", dependencies: [.product(name: "PlatformServices", package: "PlatformServices")]),
        .target(name: "ImageDecodeHelperCore", dependencies: ["ImageDecodeIsolated", .product(name: "PlatformServices", package: "PlatformServices")]),
        .testTarget(name: "ImageDecodeIsolatedTests", dependencies: [
            "ImageDecodeIsolated",
            "ImageDecodeHelperCore",
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "BoundedInflate", package: "BoundedInflate"),
        ]),
    ]
)
