// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "LoomStore",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomStore", targets: ["LoomStore"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ],
    targets: [
        .target(
            name: "LoomStore",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomAssetClient", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ],
            path: "Sources/LoomStore"),
        .testTarget(
            name: "LoomStoreTests",
            dependencies: [
                "LoomStore",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomGalleryDemos", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTools", package: "Loom"),
            ],
            path: "Tests/LoomStoreTests"),
    ]
)
