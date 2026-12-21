// swift-tools-version:5.5

import PackageDescription

let common: [Target.Dependency] = [
    .product(name: "SharedCore", package: "SharedCore"),
]

let package = Package(
    name: "TelegramContext",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramContext", targets: ["TelegramContext"]),
        .library(name: "TelegramContextShare", targets: ["TelegramContextShare"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "TelegramContext",
            dependencies: common,
            path: "Sources/TelegramContext"),
        .target(
            name: "TelegramContextShare",
            dependencies: common,
            path: "Sources/TelegramContextShare",
            swiftSettings: [.define("SHARE")]),
        .testTarget(name: "TelegramContextTests", dependencies: ["TelegramContext"] + common),
    ]
)
