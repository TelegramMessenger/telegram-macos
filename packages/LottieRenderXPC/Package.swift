// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "LottieRenderXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LottieRenderXPC", targets: ["LottieRenderXPC"]),
        .library(name: "LottieRenderServer", targets: ["LottieRenderServer"]),
    ],
    dependencies: [
        .package(name: "TLottie", path: "../TLottie"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
    ],
    targets: [
        .target(
            name: "LottieRenderXPC",
            path: "Sources/LottieRenderXPC"),
        .target(
            name: "LottieRenderBootstrap",
            path: "Sources/LottieRenderBootstrap"),
        .target(
            name: "LottieRenderServer",
            dependencies: [
                "LottieRenderXPC",
                "LottieRenderBootstrap",
                .product(name: "BoundedInflateNative", package: "BoundedInflate"),
                .product(name: "TLottie", package: "TLottie"),
            ],
            path: "Sources/LottieRenderServer"),
        .testTarget(
            name: "LottieRenderXPCTests",
            dependencies: [
                "LottieRenderXPC",
                "LottieRenderServer",
                .product(name: "TLottie", package: "TLottie"),
            ],
            path: "Tests/LottieRenderXPCTests"),
    ]
)
