// swift-tools-version:5.5

import PackageDescription

let common: [Target.Dependency] = [
    .product(name: "SharedCore", package: "SharedCore"), .product(name: "LoomUI", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
]

let package = Package(
    name: "TelegramContext",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramContext", targets: ["TelegramContext"]),
        .library(name: "ContextTestSupport", targets: ["ContextTestSupport"]),
        .library(name: "AccountTestSupport", targets: ["AccountTestSupport"]),
        .library(name: "TelegramContextShare", targets: ["TelegramContextShare"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "SharedCore", path: "../SharedCore"),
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
        .target(name: "ContextTestSupport", dependencies: common + ["TelegramContext"]),
        .target(name: "AccountTestSupport", dependencies: [.product(name: "SharedCore", package: "SharedCore")]),
        .testTarget(name: "TelegramContextTests", dependencies: ["TelegramContext", "AccountTestSupport", .product(name: "SharedCore", package: "SharedCore")]),
    ]
)
