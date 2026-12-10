// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AssistantStudio",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AssistantStudio", targets: ["AssistantStudio"]),
        .library(name: "AssistantStudioLab", targets: ["AssistantStudioLab"]),
        .executable(name: "assistant-guide", targets: ["AssistantStudioGuide"]),
        .executable(name: "assistant-lab", targets: ["AssistantStudioLabCLI"])
    ],
    dependencies: [
        .package(path: "../Loom"),
        .package(path: "../LoomDeveloperBridge"),
        .package(path: "../LoomPlugins"),
        .package(path: "../LoomCompilerXPC"),
        .package(path: "../LoomWidgets"),
        .package(path: "../LoomStore"),
        .package(path: "../LoomTelegramAPI"),
        .package(name: "LoomTelegram", path: "../LoomTelegram")
    ],
    targets: [
        .target(name: "AssistantStudio", dependencies: [
            .product(name: "LoomDeveloperBridge", package: "LoomDeveloperBridge"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomTools", package: "Loom"),
            .product(name: "Loom3D", package: "Loom"),
            .product(name: "LoomPlugins", package: "LoomPlugins"),
            .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
            .product(name: "LoomWidgets", package: "LoomWidgets"),
            .product(name: "LoomStore", package: "LoomStore"),
            .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomTelegramAddons", package: "LoomCompilerXPC")
        ], exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .executableTarget(name: "AssistantStudioGuide", dependencies: ["AssistantStudio"]),
        .target(name: "AssistantStudioLab", dependencies: [
            "AssistantStudio",
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomTools", package: "Loom"),
            .product(name: "LoomPlugins", package: "LoomPlugins"),
            .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
            .product(name: "LoomStore", package: "LoomStore"),
            .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI")
        ]),
        .executableTarget(name: "AssistantStudioLabCLI", dependencies: ["AssistantStudioLab"]),
        .testTarget(name: "AssistantStudioTests", dependencies: [
            .product(name: "LoomAssetServer", package: "Loom"),
            "AssistantStudio",
            "AssistantStudioLab",
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomTools", package: "Loom"),
            .product(name: "LoomPlugins", package: "LoomPlugins"),
            .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
            .product(name: "LoomWidgets", package: "LoomWidgets"),
            .product(name: "LoomStore", package: "LoomStore"),
            .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI")
        ])
    ]
)
