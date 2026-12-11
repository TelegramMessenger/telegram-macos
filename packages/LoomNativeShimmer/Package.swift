// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "LoomNativeShimmer",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "LoomNativeShimmer", targets: ["LoomNativeShimmer"])],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(name: "LoomNativeShimmer", dependencies: [
            .product(name: "SharedCore", package: "SharedCore"),
        ]),
    ]
)
