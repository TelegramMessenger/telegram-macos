// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let isMac = Context.environment["LOOM_ANDROID_HOST"] == nil
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let isMac = false
let portableOnly = true
#endif
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let hasEngine = !portableOnly || !engine.isEmpty

let renderingPackages: [Package.Dependency] = [
    .package(name: "SharedCore", path: "../SharedCore"),
    .package(name: "PlatformServices", path: "../PlatformServices"),
    .package(name: "TelegramContext", path: "../TelegramContext"),
    .package(name: "TelegramTheme", path: "../TelegramTheme"),
    .package(name: "InputView", path: "../InputView"),
    .package(name: "DocumentXPC", path: "../DocumentXPC"),
    .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
    .package(name: "SwiftMath", path: "../SwiftMath"),
]
let nativeRendering: [Target.Dependency] = [
    .product(name: "PlatformTextMac", package: "PlatformMac", condition: .when(platforms: [.macOS])),
    .product(name: "MacPixels", package: "PlatformMac", condition: .when(platforms: [.macOS])),
]
let nativeTests: [Target.Dependency] = [
    .product(name: "DocumentXPC", package: "DocumentXPC"),
    .product(name: "PlatformMac", package: "PlatformMac"), .product(name: "PlatformTextMac", package: "PlatformMac"),
]

let engineValues: [Target.Dependency] = engine.isEmpty ? [] : [
    .product(name: "InAppSettings", package: "InAppSettings"),
    .product(name: "Postbox", package: "TelegramEngine"),
    .product(name: "TelegramCore", package: "TelegramEngine"),
    .product(name: "TelegramMediaResources", package: "TelegramMediaResources"),
    .product(name: "DocumentRecords", package: "DocumentXPC"),
]
let values: [Target.Dependency] = portableOnly
    ? [.product(name: "Colors", package: "Strings"), .product(name: "Strings", package: "Strings")] + engineValues
    : [.product(name: "SharedCore", package: "SharedCore"), .product(name: "DocumentRecords", package: "DocumentXPC")]
let core: [Target] = [
    .target(
        name: "InstantPageCore",
        dependencies: [.product(name: "LoomCore", package: "Loom"), .product(name: "CodeHighlightXPC", package: "TelegramXPC")] + values,
        exclude: hasEngine ? [] : ["Article"]),
    .testTarget(
        name: "InstantPageCoreTests",
        dependencies: ["InstantPageCore", .product(name: "LoomCore", package: "Loom"), .product(name: "CodeHighlightXPC", package: "TelegramXPC")] + values,
        exclude: hasEngine ? [] : ["Article"]),
]

let portablePackages: [Package.Dependency] = [.package(name: "Strings", path: "../Strings")] + (hasEngine ? [
    .package(name: "TelegramEngine", path: engine), .package(name: "InAppSettings", path: "../InAppSettings"),
    .package(name: "TelegramMediaResources", path: "../TelegramMediaResources"),
] : [])
let macPackages: [Package.Dependency] = isMac ? [.package(name: "PlatformMac", path: "../PlatformMac")] : []
let testServices: [Target.Dependency] = [.product(name: "CodeHighlightXPC", package: "TelegramXPC")] + (portableOnly ? [
    .product(name: "DocumentXPC", package: "DocumentXPC"), .product(name: "PlatformServices", package: "PlatformServices"),
] : nativeTests)
let rendering: [Target] = [
    .target(
        name: "InstantPageRendering",
        dependencies: [
            "InstantPageCore",
            .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "ChatInputText", package: "InputView"),
            .product(name: "DocumentXPC", package: "DocumentXPC"),
            .product(name: "MessageTypes", package: "ChatModeTypes"),
            .product(name: "SwiftMath", package: "SwiftMath"),
        ] + (isMac ? nativeRendering : []),
        exclude: isMac ? ["Portable"] : []),
    .testTarget(
        name: "InstantPageRenderingTests",
        dependencies: [
            "InstantPageRendering",
            .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "ChatModeTypes", package: "ChatModeTypes"),
        ] + testServices,
        exclude: portableOnly ? [
            "DocumentPreviewTests.swift",
        ] : []),
]

let package = Package(
    name: "InstantPageRendering",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "InstantPageCore", targets: ["InstantPageCore"])]
        + (hasEngine ? [.library(name: "InstantPageRendering", targets: ["InstantPageRendering"])] : []),
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "TelegramXPC", path: "../TelegramXPC"),
    ] + (portableOnly ? portablePackages : []) + macPackages + (hasEngine ? renderingPackages : []),
    targets: core + (hasEngine ? rendering : [])
)
