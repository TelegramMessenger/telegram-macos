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
        .package(name: "LoomStore", path: "../LoomStore"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
    ],
    targets: [
        .target(name: "LoomTelegramAddons", dependencies: [
            .product(name: "LoomTelegram", package: "LoomTelegram"),
        ]),
        .target(
            name: "LoomCompilerXPC",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomStore", package: "LoomStore"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            ],
            path: "Sources/LoomCompilerXPC"),
        .target(
            name: "LoomCompilerServer",
            dependencies: [
                "LoomCompilerXPC",
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                "LoomTelegramAddons",
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/LoomCompilerServer"),
        .testTarget(
            name: "LoomCompilerXPCTests",
            dependencies: [
                "LoomCompilerXPC",
                "LoomCompilerServer",
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                "LoomTelegramAddons",
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "LoomTelegramLab", package: "LoomTelegramAPI"),
                .product(name: "LoomTools", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Tests/LoomCompilerXPCTests"),
    ]
)
