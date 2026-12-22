// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "InputView",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "InputView", targets: ["InputView"])],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "FoundationUtils", path: "../FoundationUtils"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Strings", path: "../Strings"),
        .package(name: "ColorPalette", path: "../ColorPalette"),
        .package(name: "Localization", path: "../Localization"),
        .package(name: "Postbox", path: "../../submodules/telegram-ios/submodules/Postbox"),
        .package(name: "SSignalKit", path: "../../submodules/telegram-ios/submodules/SSignalKit"),
        .package(name: "TelegramCore", path: "../../submodules/telegram-ios/submodules/TelegramCore"),
    ],
    targets: [
        .target(
            name: "InputView",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUIShared", package: "Loom"),
                .product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "FoundationUtils", package: "FoundationUtils"),
                .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "Strings", package: "Strings"),
                .product(name: "Colors", package: "Strings"), .product(name: "ColorEquality", package: "Strings"),
                .product(name: "Localization", package: "Localization"), .product(name: "ColorPalette", package: "ColorPalette"),
                .product(name: "Postbox", package: "Postbox"), .product(name: "SwiftSignalKit", package: "SSignalKit"),
                .product(name: "TelegramCore", package: "TelegramCore"),
            ],
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "InputViewTests",
            dependencies: [
                "InputView", .product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "LoomUIShared", package: "Loom"),
                .product(name: "FoundationUtils", package: "FoundationUtils"), .product(name: "Colors", package: "Strings"),
                .product(name: "ColorEquality", package: "Strings"),
            ]),
    ]
)
