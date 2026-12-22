// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "InAppSettings",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "InAppSettings",
            targets: ["InAppSettings"]),
    ],
    dependencies: [
        .package(name: "SSignalKit", path: "../../submodules/telegram-ios/submodules/SSignalKit"),
        .package(name: "Postbox", path: "../../submodules/telegram-ios/submodules/Postbox"),
        .package(name: "TelegramCore", path: "../../submodules/telegram-ios/submodules/TelegramCore"),
        .package(name: "Strings", path: "../Strings"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ],
    targets: [
        .target(
            name: "InAppSettings",
            dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit", condition: nil),
                           .product(name: "Postbox", package: "Postbox", condition: nil),
                           .product(name: "Strings", package: "Strings", condition: nil),
                           .product(name: "PlatformServices", package: "PlatformServices"),
                           .product(name: "TelegramCore", package: "TelegramCore", condition: nil)]),
        .testTarget(name: "InAppSettingsTests", dependencies: ["InAppSettings", .product(name: "Postbox", package: "Postbox")]),
    ]
)
