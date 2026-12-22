// swift-tools-version:5.9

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
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "MetalEngine", path: "../../submodules/telegram-ios/submodules/MetalEngine"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ],
    targets: [
        .target(name: "SceneSimulation", path: "Simulation"),
        .target(
            name: "RadialDust",
            dependencies: ["SceneSimulation", .product(name: "PlatformServices", package: "PlatformServices")],
            path: "Sources/DustLayer/RadialDust"),
        .target(
            name: "SceneEffects",
            dependencies: [
                "RadialDust", "SceneSimulation",
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "MetalEngine", package: "MetalEngine", condition: nil),
                .product(name: "LottiePlayer", package: "LottiePlayer", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ],
            path: "Sources",
            exclude: ["DustLayer/RadialDust", "DustLayer/loki_header.metal", "Loom"],
            plugins: [
                .plugin(name: "LoomScreensPlugin", package: "LoomTelegram"),
            ]),
        .testTarget(
            name: "SceneEffectsTests",
            dependencies: [
                "SceneEffects", "SceneSimulation",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Tests/SceneEffectsTests",
            exclude: ["Fixtures"]),
    ]
)
