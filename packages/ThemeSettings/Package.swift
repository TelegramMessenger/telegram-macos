// swift-tools-version:5.5
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "ThemeSettings",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "ThemeSettings",
            targets: ["ThemeSettings"]),
    ],
    dependencies: [
        .package(name: "ColorPalette", path: "../ColorPalette"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Strings", path: "../Strings"),
        .package(name: "Postbox", path: "../../submodules/telegram-ios/submodules/Postbox"),
        .package(name: "TelegramCore", path: "../../submodules/telegram-ios/submodules/TelegramCore"),
        .package(name: "InAppSettings", path: "../InAppSettings"),
    ],
    targets: [
        .target(
            name: "ThemeSettings",
            dependencies: [
                .product(name: "ColorPalette", package: "ColorPalette", condition: nil),
                .product(name: "Postbox", package: "Postbox", condition: nil),
                .product(name: "Strings", package: "Strings"), .product(name: "Colors", package: "Strings"),
                .product(name: "InAppSettings", package: "InAppSettings", condition: nil),
                .product(name: "TelegramCore", package: "TelegramCore", condition: nil)
            ]),
        .testTarget(
            name: "ThemeSettingsTests",
            dependencies: ["ThemeSettings", .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "Colors", package: "Strings"), .product(name: "TelegramCore", package: "TelegramCore")],
            path: "Tests/ThemeSettingsTests",
            exclude: ["palette-coding-golden.json"]),
    ]
)
