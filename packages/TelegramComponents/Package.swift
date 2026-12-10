// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "TelegramComponents",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramComponents", targets: ["TelegramComponents"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "TelegramComponents",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/TelegramComponents"),
    ]
)
