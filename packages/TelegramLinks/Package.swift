// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "TelegramLinks",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "TelegramLinks", targets: ["TelegramLinks"])],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ],
    targets: [
        .target(name: "TelegramLinks", dependencies: [
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramRust", package: "TelegramRust"),
        ]),
        .testTarget(name: "TelegramLinksTests", dependencies: ["TelegramLinks"]),
    ]
)
