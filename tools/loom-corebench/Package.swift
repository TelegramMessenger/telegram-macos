// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "CoreBench",
    platforms: [.macOS(.v10_15)],
    dependencies: [
        .package(path: "../../packages/Loom"),
        .package(path: "../../packages/LoomTelegram"),
    ],
    targets: [
        .executableTarget(
            name: "CoreBench",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ]
        )
    ]
)
