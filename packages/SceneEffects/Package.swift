// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "SceneEffects",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "SceneEffects",
            targets: ["SceneEffects"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "MetalEngine", path: "../../submodules/telegram-ios/submodules/MetalEngine"),
        .package(name: "Loom", path: "../Loom"),
    ],
    targets: [
        .target(
            name: "SceneEffects",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "MetalEngine", package: "MetalEngine", condition: nil),
                .product(name: "TelegramMedia", package: "TelegramMedia", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources"),
    ]
)
