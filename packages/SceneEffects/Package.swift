// swift-tools-version:5.9

import PackageDescription

let geometry: Target.Dependency = .product(name: "LoomGeometry", package: "Loom")
let simulations: [Target] = [
    .target(name: "SceneSimulation", dependencies: [geometry], path: "Simulation"),
    .target(name: "RadialDust", dependencies: ["SceneSimulation", geometry], path: "Sources/DustLayer/RadialDust"),
    .target(name: "SceneEffectsCore", dependencies: ["SceneSimulation"]),
]
let models: [Target.Dependency] = ["RadialDust", "SceneSimulation", "SceneEffectsCore"]
let tests: [Target.Dependency] = ["SceneEffects"]
let excluded = ["DustLayer/RadialDust", "DustLayer/loki_header.metal", "Loom", "SceneEffectsCore"]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if !portableOnly {
package = Package(
    name: "SceneEffects",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "SceneEffects",
            targets: ["SceneEffects"]),
        .library(
            name: "SceneEffectsCore",
            targets: ["SceneEffectsCore"]),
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
    targets: simulations + [
        .target(
            name: "SceneEffects",
            dependencies: models + [
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "MetalEngine", package: "MetalEngine", condition: nil),
                .product(name: "LottiePlayer", package: "LottiePlayer", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "LoomAppKit", package: "LoomAppKit"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ],
            path: "Sources",
            exclude: excluded,
            plugins: [
                .plugin(name: "LoomScreensPlugin", package: "LoomTelegram"),
            ]),
        .testTarget(
            name: "SceneEffectsCoreTests",
            dependencies: ["SceneEffectsCore", "SceneSimulation", "RadialDust"]),
        .testTarget(
            name: "SceneEffectsTests",
            dependencies: tests + [
                .product(name: "LoomAppKit", package: "LoomAppKit"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Tests/SceneEffectsTests"),
    ]
)
} else {
package = Package(
    name: "SceneEffects",
    products: [
        .library(name: "SceneEffects", targets: ["SceneEffects"]),
        .library(name: "SceneEffectsCore", targets: ["SceneEffectsCore"]),
    ],
    dependencies: [.package(name: "Loom", path: "../Loom")],
    targets: simulations + [
        .target(name: "SceneEffects", dependencies: models, path: "Sources", exclude: excluded + [
            "Confetti.swift", "CustomReactionEffect.swift", "EmojiAnimationEffect.swift",
            "PremiumScene.swift", "RadialDustExports.swift", "SceneEffectsHooks.swift",
            "DustLayer/DustLayer.swift", "DustLayer/ThemeDissolve.swift", "DustLayer/DustEffectShaders.metal",
            "DustLayer/ThemeDissolveShaders.metal", "DustLayer/loki.metal",
            "InteractiveDiamond/DiamondRenderer.swift",
            "InteractiveDiamond/GramDiamond.metal", "InteractiveDiamond/InteractiveDiamondHostedLayer.swift",
            "InteractiveDiamond/InteractiveDiamondLayer.swift", "InteractiveDiamond/InteractiveDiamondView.swift",
        ]),
        .testTarget(
            name: "SceneEffectsCoreTests",
            dependencies: ["SceneEffectsCore", "SceneSimulation", "RadialDust"]),
    ]
)
}
