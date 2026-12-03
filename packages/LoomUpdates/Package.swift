// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "LoomUpdates",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomUpdates", targets: ["LoomUpdates"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
    ],
    targets: [
        .target(
            name: "LoomUpdates",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "BoundedInflate", package: "BoundedInflate"),
            ],
            path: "Sources/LoomUpdates"),
        .testTarget(
            name: "LoomUpdatesTests",
            dependencies: [
                "LoomUpdates",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
            ],
            path: "Tests/LoomUpdatesTests"),
    ]
)
