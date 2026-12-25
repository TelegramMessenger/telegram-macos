// swift-tools-version: 5.9
import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

#if os(Linux) || os(Windows)
let toolsGallery: [Target.Dependency] = [.product(name: "LoomToolsGallery", package: "Loom")]
#else
let toolsGallery: [Target.Dependency] = []
#endif
let windowsStack: LinkerSetting = .unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))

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
], linkerSettings: [windowsStack])

let assistantStudio: Target = .target(name: "AssistantStudio", dependencies: [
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
] + toolsGallery, exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")])

let macOnlyTestDeps: [Target.Dependency] = portableOnly ? [] : [
    "AssistantStudioEditor",
    .product(name: "LoomAssetServer", package: "Loom"),
    .product(name: "PlatformMac", package: "PlatformMac"),
]

let macOnlyTestFiles: [String] = portableOnly ? [
    "DeveloperBubbleDropTests.swift",
    "DeveloperPanelUITests.swift",
    "DeveloperSessionTests.swift",
    "FailureTests.swift",
    "LoomDeveloperEditorTests.swift",
] : []

let assistantStudioTests: Target = .testTarget(name: "AssistantStudioTests", dependencies: [
    "AssistantStudio",
    "StudioCore",
    .product(name: "LoomAssetCore", package: "Loom"),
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
    .product(name: "PlatformServices", package: "PlatformServices")
] + toolsGallery + macOnlyTestDeps, exclude: macOnlyTestFiles, linkerSettings: [windowsStack])

let macTargets: [Target] = portableOnly ? [] : [
    .target(name: "AssistantStudioEditor", dependencies: [
        "AssistantStudio",
        "StudioCore",
        .product(name: "LoomCore", package: "Loom"),
        .product(name: "LoomCompiler", package: "Loom"),
        .product(name: "LoomUI", package: "Loom"),
        .product(name: "LoomTools", package: "Loom"),
        .product(name: "LoomPlugins", package: "LoomPlugins")
    ]),
]

let macDeps: [Package.Dependency] = portableOnly ? [] : [.package(name: "PlatformMac", path: "../PlatformMac")]

let package = Package(
    name: "AssistantStudio",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AssistantStudio", targets: portableOnly ? ["AssistantStudio"] : ["AssistantStudio", "AssistantStudioEditor"]),
        .executable(name: "assistant-guide", targets: ["AssistantStudioGuide"])
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(path: "../Loom"),
        .package(path: "../LoomStore"),
        .package(path: "../LoomPlugins"),
        .package(path: "../LoomCompilerXPC"),
        .package(path: "../LoomWidgets"),
        .package(path: "../LoomTelegramAPI"),
        .package(name: "LoomTelegram", path: "../LoomTelegram")
    ] + macDeps,
    targets: [
        studioCore,
        studioCoreTests,
        assistantStudio,
        .executableTarget(name: "AssistantStudioGuide", dependencies: ["AssistantStudio"]),
        assistantStudioTests,
    ] + macTargets
)
