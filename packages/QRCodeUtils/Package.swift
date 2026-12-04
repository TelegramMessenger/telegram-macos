// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "QRCodeUtils",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "QRCodeUtils", targets: ["QRCodeUtils"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "QRCodeUtils",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/QRCodeUtils"),
    ]
)
