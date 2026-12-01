// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "InlineStickers",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InlineStickers", targets: ["InlineStickers"]),
        .library(name: "InlineStickersShare", targets: ["InlineStickersShare"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "InlineStickers",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/InlineStickers"),
        .target(
            name: "InlineStickersShare",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/InlineStickersShare",
            swiftSettings: [.define("SHARE")]),
    ]
)
