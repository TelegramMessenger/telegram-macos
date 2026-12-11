// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ComponentLab",
    platforms: [.macOS(.v10_15)],
    products: [
        .executable(name: "component-lab", targets: ["ComponentLab"]),
    ],
    dependencies: [
        .package(path: "../../packages/Loom"),
        .package(path: "../../packages/LoomTelegram"),
        .package(path: "../../packages/SharedCore"),
        .package(path: "../../packages/LoomNativeShimmer"),
    ],
    targets: [
        .executableTarget(name: "ComponentLab", dependencies: [
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "LoomNativeShimmer", package: "LoomNativeShimmer"),
            "RevealOptions",
        ]),
        .target(name: "RevealOptions", dependencies: [.product(name: "SharedCore", package: "SharedCore")], path: "Sources/RevealOptions"),
    ]
)
