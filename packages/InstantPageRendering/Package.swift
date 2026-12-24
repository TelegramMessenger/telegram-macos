// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let hasEngine = !portableOnly || !engine.isEmpty

let engineValues: [Target.Dependency] = engine.isEmpty ? [] : [
    .product(name: "InAppSettings", package: "InAppSettings"),
    .product(name: "Postbox", package: "TelegramEngine"),
    .product(name: "TelegramCore", package: "TelegramEngine"),
]
let values: [Target.Dependency] = portableOnly
    ? [.product(name: "Colors", package: "Strings"), .product(name: "Strings", package: "Strings")] + engineValues
    : [.product(name: "SharedCore", package: "SharedCore")]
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

let package = Package(
    name: "InstantPageRendering",
    platforms: [.macOS(.v10_13)],
    products: portableOnly ? [.library(name: "InstantPageCore", targets: ["InstantPageCore"])] : [
        .library(name: "InstantPageRendering", targets: ["InstantPageRendering"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "TelegramXPC", path: "../TelegramXPC"),
    ] + (portableOnly ? [.package(name: "Strings", path: "../Strings")] : [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "DocumentXPC", path: "../DocumentXPC"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"), .package(name: "InputView", path: "../InputView"),
    ]) + (portableOnly && hasEngine ? [.package(name: "TelegramEngine", path: engine), .package(name: "InAppSettings", path: "../InAppSettings")] : []),
    targets: core + (portableOnly ? [] : [
        .target(
            name: "InstantPageRendering",
            dependencies: [
                "InstantPageCore",
                .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformTextMac", package: "PlatformMac", condition: .when(platforms: [.macOS])),
                .product(name: "DocumentXPC", package: "DocumentXPC"),
                .product(name: "MacPixels", package: "PlatformMac", condition: .when(platforms: [.macOS])),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "ThemeInk", package: "TelegramTheme", condition: .when(platforms: [.linux, .windows, .android])),
                .product(name: "TelegramUtils", package: "TelegramUtils"), .product(name: "ChatInputText", package: "InputView"),
            ]),
        .testTarget(
            name: "InstantPageRenderingTests",
            dependencies: [
                "InstantPageRendering",
                .product(name: "DocumentXPC", package: "DocumentXPC"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "PlatformMac", package: "PlatformMac"),
                .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
            ]),
    ])
)
