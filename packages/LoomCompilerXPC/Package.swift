// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "LoomCompilerXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomCompilerXPC", targets: ["LoomCompilerXPC"]),
        .library(name: "LoomCompilerServer", targets: ["LoomCompilerServer"]),
        .library(name: "LoomTelegramAddons", targets: ["LoomTelegramAddons"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
    ],
    targets: [
        .target(name: "LoomTelegramAddons", dependencies: [
            .product(name: "LoomTelegram", package: "LoomTelegram"),
        ]),
        .target(
            name: "LoomCompilerContract",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            ],
            path: "Sources/LoomCompilerContract"),
        .target(
            name: "LoomCompilerCore",
            dependencies: [
                "LoomCompilerContract",
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                "LoomTelegramAddons",
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            ],
            path: "Sources/LoomCompilerCore"),
        .target(
            name: "LoomCompilerXPC",
            dependencies: [
                "LoomCompilerContract",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/LoomCompilerXPC"),
        .target(
            name: "LoomCompilerServer",
            dependencies: [
                "LoomCompilerContract",
                "LoomCompilerCore",
                "LoomCompilerXPC",
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/LoomCompilerServer"),
        .testTarget(
            name: "LoomCompilerCoreTests",
            dependencies: [
                "LoomCompilerContract",
                "LoomCompilerCore",
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
            ],
            path: "Tests/LoomCompilerCoreTests"),
        .testTarget(
            name: "LoomCompilerXPCTests",
            dependencies: [
                "LoomCompilerXPC",
                "LoomCompilerServer",
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                "LoomTelegramAddons",
                .product(name: "LoomTools", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Tests/LoomCompilerXPCTests"),
    ]
)
