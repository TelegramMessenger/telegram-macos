// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "ArchiveUtils",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ArchiveUtils", targets: ["ArchiveUtils"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "Zip", path: "../../submodules/Zip"),
    ],
    targets: [
        .target(
            name: "ArchiveUtils",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "Zip", package: "Zip", condition: nil),
            ],
            path: "Sources/ArchiveUtils"),
    ]
)
