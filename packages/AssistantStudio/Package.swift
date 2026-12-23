// swift-tools-version: 5.9
import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if portableOnly {
package = Package(
    name: "AssistantStudio",
    targets: [
        .target(
            name: "AssistantStudio",
            path: "Sources/AssistantStudio/Portable"),
        .testTarget(
            name: "AssistantStudioTests",
            dependencies: ["AssistantStudio"],
            path: "Tests/AssistantStudioTests/Portable"),
    ]
)
} else {
package = Package(
    name: "AssistantStudio",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AssistantStudio", targets: ["AssistantStudio"]),
        .executable(name: "assistant-guide", targets: ["AssistantStudioGuide"])
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(path: "../Loom"),
        .package(path: "../LoomStore"),
        .package(path: "../LoomPlugins"),
        .package(path: "../LoomCompilerXPC"),
        .package(path: "../LoomWidgets"),
        .package(path: "../LoomTelegramAPI"),
        .package(name: "LoomTelegram", path: "../LoomTelegram")
    ],
    targets: [
        .target(name: "AssistantStudio", dependencies: [
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "LoomDeveloperBridge", package: "LoomStore"),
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
        ], exclude: ["Loom"], resources: [.copy("StudioResources")], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .executableTarget(name: "AssistantStudioGuide", dependencies: ["AssistantStudio"]),
        .testTarget(name: "AssistantStudioTests", dependencies: [
            .product(name: "LoomAssetServer", package: "Loom"),
            "AssistantStudio",
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomTools", package: "Loom"),
            .product(name: "LoomPlugins", package: "LoomPlugins"),
            .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
            .product(name: "LoomWidgets", package: "LoomWidgets"),
            .product(name: "LoomStore", package: "LoomStore"),
            .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "PlatformMac", package: "PlatformMac"),
            .product(name: "PlatformServices", package: "PlatformServices")
        ])
    ]
)
}
