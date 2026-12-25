// swift-tools-version:5.9

import PackageDescription

let geometry: Target.Dependency = .product(name: "LoomGeometry", package: "Loom")
let simulations: [Target] = [
    .target(name: "SceneSimulation", dependencies: [geometry], path: "Simulation"),
    .target(name: "RadialDust", dependencies: ["SceneSimulation", geometry], path: "Sources/DustLayer/RadialDust"),
    .target(name: "SceneEffectsCore", dependencies: [geometry]),
    .testTarget(name: "SceneEffectsCoreTests", dependencies: ["SceneEffectsCore", "SceneSimulation", "RadialDust"]),
]
let models: [Target.Dependency] = ["RadialDust", "SceneSimulation", "SceneEffectsCore"]
let excluded = ["DustLayer/RadialDust", "InteractiveDiamond", "Loom", "SceneEffectsCore"]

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
        .library(name: "InteractiveDiamond", targets: ["InteractiveDiamond"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "MetalEngine", path: "../../submodules/telegram-ios/submodules/MetalEngine"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ],
    targets: simulations + [
        .target(
            name: "SceneEffects",
            dependencies: models + [
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LottiePlayer", package: "LottiePlayer", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ],
            path: "Sources",
            exclude: excluded,
            plugins: [
                .plugin(name: "LoomScreensPlugin", package: "LoomTelegram"),
            ]),
        .target(name: "InteractiveDiamond", dependencies: ["SceneSimulation", "SceneEffectsCore", .product(name: "LoomUI", package: "Loom")]
            + ["InputDataUI", "MetalEngine", "PlatformServices", "SharedCore", "TelegramTheme"].map { .product(name: $0, package: $0) }),
        .testTarget(
            name: "SceneEffectsTests",
            dependencies: ["SceneEffects",
                .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
            ] + (portableOnly ? [.product(name: "LoomSignalBridge", package: "SharedCore")] : [
                "InteractiveDiamond", .product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "PlatformMac", package: "PlatformMac"),
            ]),
            path: "Tests/SceneEffectsTests",
            exclude: portableOnly ? ["SceneEffectsShaderLibraryTests.swift", "ThemeDissolveMacTests.swift"] : []),
    ]
)

if portableOnly && hasEngine {
    package.products.removeAll { $0.name == "InteractiveDiamond" }
    package.dependencies.removeAll { ["PlatformMac", "MetalEngine", "LoomAppKit"].contains($0.name ?? "") }
    package.targets.removeAll { $0.name == "InteractiveDiamond" }
    package.targets.first { $0.name == "SceneEffects" }?.dependencies.append(.product(name: "LoomSignalBridge", package: "SharedCore"))
} else if portableOnly {
    package.products = []
    package.dependencies = [.package(name: "Loom", path: "../Loom")]
    package.targets = simulations
}
