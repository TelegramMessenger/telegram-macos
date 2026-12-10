// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "LoomPeerImages",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomPeerImages", targets: ["LoomPeerImages"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
    ],
    targets: [
        .target(name: "LoomPeerImages", dependencies: [
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
        ]),
    ]
)
