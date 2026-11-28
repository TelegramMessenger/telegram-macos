// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "SystemPermissions",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "SystemPermissions", targets: ["SystemPermissions"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "SystemPermissions",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/SystemPermissions"),
    ]
)
