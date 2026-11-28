// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "ExternalVideoUtils",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ExternalVideoUtils", targets: ["ExternalVideoUtils"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "InAppVideoServices", path: "../InAppVideoServices"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
    ],
    targets: [
        .target(
            name: "ExternalVideoUtils",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InAppVideoServices", package: "InAppVideoServices", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
            ],
            path: "Sources/ExternalVideoUtils"),
    ]
)
