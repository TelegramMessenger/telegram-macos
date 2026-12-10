// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "LoomTelegramEngineReads",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomTelegramEngineReads", targets: ["LoomTelegramEngineReads"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "LoomTelegramEngineReads",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "SharedCore", package: "SharedCore"),
            ]
        ),
        .testTarget(
            name: "LoomTelegramEngineReadsTests",
            dependencies: [
                "LoomTelegramEngineReads",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
            ]
        ),
    ]
)
