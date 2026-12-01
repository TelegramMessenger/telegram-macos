// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "ProxyUtils",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ProxyUtils", targets: ["ProxyUtils"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "ProxyUtils",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/ProxyUtils"),
    ]
)
