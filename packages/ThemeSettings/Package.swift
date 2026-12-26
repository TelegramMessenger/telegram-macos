// swift-tools-version:5.5
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let engine = ProcessInfo.processInfo.environment["TELEGRAM_ENGINE"] ?? ""
if portableOnly && engine.isEmpty {
    FileHandle.standardError.write(Data("TELEGRAM_ENGINE is not set: run tools/engine/stage.py <folder> and set it to the absolute path of that folder\n".utf8))
    exit(1)
}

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
    ] + (portableOnly ? [.package(name: "TelegramEngine", path: engine)] : [
        .package(name: "Postbox", path: "../../submodules/telegram-ios/submodules/Postbox"),
        .package(name: "TelegramCore", path: "../../submodules/telegram-ios/submodules/TelegramCore"),
    ]) + [.package(name: "InAppSettings", path: "../InAppSettings")],
    targets: [
        .target(
            name: "ThemeSettings",
            dependencies: [
                .product(name: "ColorPalette", package: "ColorPalette", condition: nil),
                .product(name: "Postbox", package: portableOnly ? "TelegramEngine" : "Postbox", condition: nil),
                .product(name: "Strings", package: "Strings"), .product(name: "Colors", package: "Strings"),
                .product(name: "InAppSettings", package: "InAppSettings", condition: nil),
                .product(name: "TelegramCore", package: portableOnly ? "TelegramEngine" : "TelegramCore", condition: nil)
            ]),
        .testTarget(
            name: "ThemeSettingsTests",
            dependencies: ["ThemeSettings", .product(name: "InAppSettings", package: "InAppSettings"), .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "Colors", package: "Strings"), .product(name: "TelegramCore", package: portableOnly ? "TelegramEngine" : "TelegramCore")],
            path: "Tests/ThemeSettingsTests",
            exclude: ["palette-coding-golden.json"]),
    ]
)
