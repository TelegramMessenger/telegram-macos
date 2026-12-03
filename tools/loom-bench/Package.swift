// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LoomBench",
    platforms: [.macOS(.v10_15)],
    products: [
        .executable(name: "loom-bench", targets: ["LoomBench"]),
        .library(name: "LoomBenchKit", targets: ["LoomBenchKit"]),
        .executable(name: "loom-physics-bench", targets: ["LoomPhysicsBench"]),
        .executable(name: "loom-game-bench", targets: ["LoomGameBench"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../../packages/Loom"),
        .package(name: "LoomTelegram", path: "../../packages/LoomTelegram"),
    ],
    targets: [
        .target(name: "LoomBenchKit", dependencies: [
            .product(name: "LoomBenchSupport", package: "Loom"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomCompiler", package: "Loom"),
        ]),
        .executableTarget(name: "LoomBench", dependencies: ["LoomBenchKit"]),
        .executableTarget(name: "LoomPhysicsBench", dependencies: [
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomGalleryDemos", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomTools", package: "Loom"),
            .product(name: "Loom2D", package: "Loom"),
            .product(name: "Loom3D", package: "Loom"),
            .product(name: "Loom3DPhysics", package: "Loom"),
        ]),
        .executableTarget(name: "LoomGameBench", dependencies: [
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "Loom2D", package: "Loom"),
            .product(name: "Loom3D", package: "Loom"),
            .product(name: "Loom3DPhysics", package: "Loom"),
        ]),
    ]
)
