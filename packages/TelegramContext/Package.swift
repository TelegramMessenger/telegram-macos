// swift-tools-version:5.5

import PackageDescription

let common: [Target.Dependency] = [
    .product(name: "SharedCore", package: "SharedCore"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
]

let package = Package(
    name: "TelegramContext",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramContext", targets: ["TelegramContext"]),
        .library(name: "AccountTestSupport", targets: ["AccountTestSupport"]),
        .library(name: "TelegramContextShare", targets: ["TelegramContextShare"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "TelegramContext",
            dependencies: common + [.product(name: "LoomApp", package: "Loom")],
            path: "Sources/TelegramContext"),
        .target(
            name: "TelegramContextShare",
            dependencies: common + [.product(name: "LoomApp", package: "Loom")],
            path: "Sources/TelegramContextShare",
            swiftSettings: [.define("SHARE")]),
        .target(name: "AccountTestSupport", dependencies: [.product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SharedCore", package: "SharedCore")]),
        .testTarget(name: "TelegramContextTests", dependencies: ["TelegramContext", "AccountTestSupport", .product(name: "LoomApp", package: "Loom"), .product(name: "SharedCore", package: "SharedCore")]),
    ]
)
