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
        .package(name: "TelegramMediaUtils", path: "../TelegramMediaUtils"),
    ],
    targets: [
        .target(
            name: "QRCodeUtils",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramMediaUtils", package: "TelegramMediaUtils", condition: nil),
            ],
            path: "Sources/QRCodeUtils"),
    ]
)
