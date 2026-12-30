// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LoomStore",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomStore", targets: ["LoomStore"]),
        .library(name: "LoomUpdates", targets: ["LoomUpdates"]),
        .library(name: "LoomDeveloperBridge", targets: ["LoomDeveloperBridge"]),
        .library(name: "LoomDeveloperClient", targets: ["LoomDeveloperClient"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ],
    targets: [
        .target(
            name: "LoomStore",
            dependencies: [
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomAssetClient", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ],
            path: "Sources/LoomStore"),
        .testTarget(
            name: "LoomStoreTests",
            dependencies: [
                "LoomStore",
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomCompiler", package: "Loom"),
            ],
            path: "Tests/LoomStoreTests"),
        .target(
            name: "LoomUpdates",
            dependencies: [
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "TelegramRust", package: "TelegramRust"),
            ],
            path: "Sources/LoomUpdates"),
        .testTarget(
            name: "LoomUpdatesTests",
            dependencies: [
                "LoomUpdates",
                .product(name: "BoundedInflate", package: "BoundedInflate"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
            ],
            path: "Tests/LoomUpdatesTests"),
        .target(
            name: "DeveloperSocket",
            path: "Sources/DeveloperSocket"),
        .target(
            name: "LoomDeveloperBridge",
            dependencies: ["DeveloperSocket", .product(name: "ContentDigest", package: "BoundedInflate")],
            path: "Sources/LoomDeveloperBridge", resources: [.copy("Arguments.json")]),
        .target(
            name: "LoomDeveloperClient",
            dependencies: ["LoomDeveloperBridge"],
            path: "Sources/LoomDeveloperClient", resources: [.copy("Tools.json"), .copy("Fields.json"), .copy("Commands.json")]),
        .testTarget(
            name: "LoomDeveloperBridgeTests",
            dependencies: ["DeveloperSocket", "LoomDeveloperBridge", "LoomDeveloperClient"],
            path: "Tests/LoomDeveloperBridgeTests"),
    ]
)
