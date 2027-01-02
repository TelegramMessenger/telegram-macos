// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "ColorPalette",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "ColorPalette",
            targets: ["ColorPalette"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Strings", path: "../Strings"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ],
    targets: [
        .target(
            name: "ColorPalette",
            dependencies: [.product(name: "PlatformServices", package: "PlatformServices"), .product(name: "Strings", package: "Strings"), .product(name: "Colors", package: "Strings"), .product(name: "TelegramRust", package: "TelegramRust")],
            resources: [.copy("Palettes")]),
        .testTarget(
            name: "ColorPaletteTests",
            dependencies: ["ColorPalette", .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "Colors", package: "Strings"), .product(name: "TelegramRust", package: "TelegramRust")],
            exclude: ["palette-golden.json"]),
    ]
)
