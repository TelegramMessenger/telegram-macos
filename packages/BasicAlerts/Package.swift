// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "BasicAlerts",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "BasicAlerts", targets: ["BasicAlerts"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
    ],
    targets: [
        .target(
            name: "BasicAlerts",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
            ],
            path: "Sources/BasicAlerts"),
    ]
)
