// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("PlatformServices", "../PlatformServices"),
    ("SharedCore", "../SharedCore"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramRust", "../TelegramRust"),
]

let package = Package(
    name: "UniqueGiftBackground",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "UniqueGiftBackground", targets: ["UniqueGiftBackground"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "UniqueGiftBackground",
            dependencies: [
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/UniqueGiftBackground"),
        .testTarget(
            name: "UniqueGiftBackgroundTests",
            dependencies: [
                "UniqueGiftBackground",
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
    ]
)
