// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "RenderBench",
    platforms: [.macOS(.v10_15)],
    dependencies: [
        .package(name: "SharedCore", path: "../../../packages/SharedCore"),
        .package(name: "LoomNativeShimmer", path: "../../../packages/LoomNativeShimmer"),
    ],
    targets: [
        .executableTarget(
            name: "RenderBench",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LoomNativeShimmer", package: "LoomNativeShimmer"),
            ],
            path: "Sources/RenderBench"),
    ]
)
