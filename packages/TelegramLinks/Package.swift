// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "TelegramLinks",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "TelegramLinks", targets: ["TelegramLinks"])],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(name: "TelegramLinks", dependencies: [
            .product(name: "SharedCore", package: "SharedCore"),
        ]),
        .testTarget(name: "TelegramLinksTests", dependencies: ["TelegramLinks"]),
    ]
)
