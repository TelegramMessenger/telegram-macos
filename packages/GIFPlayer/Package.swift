// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "GIFPlayer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "GIFPlayer", targets: ["GIFPlayer"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
    ],
    targets: [
        .target(
            name: "GIFPlayer",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
            ],
            path: "Sources/GIFPlayer"),
    ]
)
