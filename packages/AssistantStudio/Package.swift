// swift-tools-version: 5.9
import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let studioCore: Target = .target(name: "StudioCore", dependencies: [
    .product(name: "LoomDeveloperBridge", package: "LoomStore"),
    .product(name: "LoomAssetWire", package: "Loom"),
    .product(name: "LoomAudioPayload", package: "Loom"),
    .product(name: "LoomCompiler", package: "Loom"),
    .product(name: "LoomCore", package: "Loom"),
    .product(name: "LoomModelPayload", package: "Loom"),
    .product(name: "LoomUI", package: "Loom"),
    .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
    .product(name: "PlatformServices", package: "PlatformServices")
], resources: [.copy("StudioResources")])
let studioCoreTests: Target = .testTarget(name: "StudioCoreTests", dependencies: [
    "StudioCore",
    .product(name: "LoomCore", package: "Loom"),
    .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
    .product(name: "LoomUI", package: "Loom")
])

let package: Package
if portableOnly {
package = Package(
    name: "AssistantStudio",
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomStore", path: "../LoomStore"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(name: "PlatformServices", path: "../PlatformServices")
    ],
    targets: [
        studioCore,
        studioCoreTests,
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
        .library(name: "AssistantStudio", targets: ["AssistantStudio", "AssistantStudioEditor"]),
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
        studioCore,
        studioCoreTests,
        .target(name: "AssistantStudio", dependencies: [
            "StudioCore",
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "LoomDeveloperBridge", package: "LoomStore"),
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
            .product(name: "LoomTelegramAddons", package: "LoomCompilerXPC")
        ], exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .target(name: "AssistantStudioEditor", dependencies: [
            "AssistantStudio",
            "StudioCore",
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomTools", package: "Loom"),
            .product(name: "LoomPlugins", package: "LoomPlugins")
        ]),
        .executableTarget(name: "AssistantStudioGuide", dependencies: ["AssistantStudio"]),
        .testTarget(name: "AssistantStudioTests", dependencies: [
            .product(name: "LoomAssetServer", package: "Loom"),
            "AssistantStudio",
            "AssistantStudioEditor",
            "StudioCore",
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
