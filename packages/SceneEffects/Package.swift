// swift-tools-version:5.9

import PackageDescription

let geometry: Target.Dependency = .product(name: "LoomGeometry", package: "Loom")
let simulations: [Target] = [
    .target(name: "SceneSimulation", dependencies: [geometry], path: "Simulation"),
    .target(name: "RadialDust", dependencies: ["SceneSimulation", geometry], path: "Sources/DustLayer/RadialDust"),
    .target(name: "SceneEffectsCore", dependencies: [geometry, .product(name: "TelegramRust", package: "TelegramRust")]),
    .testTarget(name: "SceneEffectsCoreTests", dependencies: ["SceneEffectsCore", "SceneSimulation", "RadialDust"]),
]
let models: [Target.Dependency] = ["RadialDust", "SceneSimulation", "SceneEffectsCore"]
let excluded = ["DustLayer/RadialDust", "Loom", "SceneEffectsCore"]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false

let package = Package(
    name: "SceneEffects",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "SceneEffects",
            targets: ["SceneEffects"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "LocalAnimations", path: "../LocalAnimations"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ],
    targets: simulations + [
        .target(
            name: "SceneEffects",
            dependencies: models + [
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer"),
                .product(name: "LocalAnimations", package: "LocalAnimations"),
                .product(name: "LottiePlayer", package: "LottiePlayer", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ],
            path: "Sources",
            exclude: excluded,
            plugins: [
                .plugin(name: "LoomScreensPlugin", package: "LoomTelegram"),
            ]),
        .testTarget(
            name: "SceneEffectsTests",
            dependencies: ["SceneEffects",
                .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
            ] + (portableOnly ? [.product(name: "LoomSignalBridge", package: "SharedCore")] : [
                .product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "PlatformMac", package: "PlatformMac"),
            ]),
            path: "Tests/SceneEffectsTests",
            exclude: portableOnly ? ["SceneEffectsShaderLibraryTests.swift", "ThemeDissolveMacTests.swift"] : []),
    ]
)

if portableOnly && hasEngine {
    package.dependencies.removeAll { ["PlatformMac", "LoomAppKit"].contains($0.name ?? "") }
    package.targets.first { $0.name == "SceneEffects" }?.dependencies.append(.product(name: "LoomSignalBridge", package: "SharedCore"))
} else if portableOnly {
    package.products = []
    package.dependencies = [.package(name: "Loom", path: "../Loom"), .package(name: "TelegramRust", path: "../TelegramRust")]
    package.targets = simulations
}
