// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "DiceCache",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "DiceCache", targets: ["DiceCache"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
    ],
    targets: [
        .target(
            name: "DiceCache",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
            ],
            path: "Sources/DiceCache"),
        .testTarget(name: "DiceCacheTests", dependencies: ["DiceCache"]),
    ]
)
