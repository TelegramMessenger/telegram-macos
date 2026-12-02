// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "HostedRows",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "HostedRows", targets: ["HostedRows"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "HostedRows",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/HostedRows"),
        .testTarget(
            name: "HostedRowsTests",
            dependencies: [
                "HostedRows",
                .product(name: "SharedCore", package: "SharedCore"),
            ]),
    ]
)
