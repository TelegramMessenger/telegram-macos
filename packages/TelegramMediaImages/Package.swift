// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "TelegramMediaImages",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramMediaImages", targets: ["TelegramMediaImages"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "MessageMedia", path: "../MessageMedia"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "Loom", path: "../Loom"),
    ],
    targets: [
        .target(
            name: "TelegramMediaImages",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "MessageMedia", package: "MessageMedia"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/TelegramMediaImages"),
    ]
)
