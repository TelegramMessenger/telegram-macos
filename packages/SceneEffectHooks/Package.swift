// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "SceneEffectHooks",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "SceneEffectHooks", targets: ["SceneEffectHooks"])],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
    ],
    targets: [
        .target(name: "SceneEffectHooks", dependencies: [
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
        ])
    ]
)
