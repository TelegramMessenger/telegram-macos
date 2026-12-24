// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("UniqueGiftRenderer", "../UniqueGiftRenderer"),
    ("PlatformServices", "../PlatformServices"),
    ("SharedCore", "../SharedCore"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramContext", "../TelegramContext"),
]

let package = Package(
    name: "UniqueGiftBackground",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "UniqueGiftBackground", targets: ["UniqueGiftBackground"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "UniqueGiftBackground",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PlatformGiftMac", package: "PlatformMac", condition: .when(platforms: [.macOS])),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/UniqueGiftBackground"),
        .testTarget(
            name: "UniqueGiftBackgroundTests",
            dependencies: [
                "UniqueGiftBackground",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PlatformRasterMac", package: "PlatformMac", condition: .when(platforms: [.macOS])),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "UniqueGiftRenderer", package: "UniqueGiftRenderer"),
            ]),
    ]
)
