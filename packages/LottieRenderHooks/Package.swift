// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "LottieRenderHooks",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LottieRenderHooks", targets: ["LottieRenderHooks"]),
    ],
    targets: [
        .target(
            name: "LottieRenderHooks",
            path: "Sources/LottieRenderHooks"),
    ]
)
