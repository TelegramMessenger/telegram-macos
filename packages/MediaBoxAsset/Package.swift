// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "MediaBoxAsset",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MediaBoxAsset", targets: ["MediaBoxAsset"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "MediaBoxAsset",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/MediaBoxAsset"),
    ]
)
