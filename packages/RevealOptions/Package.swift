// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "RevealOptions",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "RevealOptions", targets: ["RevealOptions"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "RevealOptions",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/RevealOptions"),
        .testTarget(
            name: "RevealOptionsTests",
            dependencies: [
                "RevealOptions",
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Tests/RevealOptionsTests"),
    ]
)
