// swift-tools-version:5.9

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let deps: [(String, String)] = [
    ("InputDataUI", "../InputDataUI"),
    ("TelegramUtils", "../TelegramUtils"),
    ("LottiePlayer", "../LottiePlayer"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
]

#if os(Windows)
let shareExcluded = ["InlineStickersContext.swift"]
let sharePlugins: [Target.PluginUsage] = [.plugin(name: "InlineStickersShareSourcePlugin")]
let windowsSupportTargets: [Target] = [
    .executableTarget(name: "InlineStickersShareCopy"),
    .plugin(name: "InlineStickersShareSourcePlugin", capability: .buildTool(), dependencies: ["InlineStickersShareCopy"]),
]
#else
let shareExcluded = ["WindowsSourceAnchor.swift"]
let sharePlugins: [Target.PluginUsage] = []
let windowsSupportTargets: [Target] = []
#endif

let inlineStickersShare: Target = .target(
    name: "InlineStickersShare",
    dependencies: [
        .product(name: "SharedCore", package: "SharedCore"),
    ],
    path: "Sources/InlineStickersShare",
    exclude: shareExcluded,
    swiftSettings: [.define("SHARE")],
    plugins: sharePlugins)
let inlineStickers: Target = .target(
    name: "InlineStickers",
    dependencies: [
        .product(name: "SharedCore", package: "SharedCore"),
        .product(name: "TelegramContext", package: "TelegramContext"),
    ])
let inlineStickersTests: Target = .testTarget(
    name: "InlineStickersTests",
    dependencies: ["InlineStickers", .product(name: "SharedCore", package: "SharedCore")])

let package = Package(
    name: "InlineStickerLayer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InlineStickerLayer", targets: ["InlineStickerLayer"]),
        .library(name: "InlineStickers", targets: ["InlineStickers"]),
        .library(name: "InlineStickersShare", targets: ["InlineStickersShare"]),
        .library(name: "InlineText", targets: ["InlineText"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "InputView", path: "../InputView"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        inlineStickersShare,
        inlineStickers,
        inlineStickersTests,
        .target(
            name: "InlineText",
            dependencies: [
                .product(name: "ChatInputText", package: "InputView"), .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
                .product(name: "LottiePlayer", package: "LottiePlayer"), .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "TelegramUtils", package: "TelegramUtils"),
            ]),
        .target(
            name: "InlineStickerLayer",
            dependencies: [
                "InlineText",
                "InlineStickers",
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "ChatInputText", package: "InputView"), .product(name: "PlatformServices", package: "PlatformServices"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/InlineStickerLayer",
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "InlineStickerLayerTests",
            dependencies: [
                "InlineStickerLayer",
                .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "SharedCore", package: "SharedCore"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Tests/InlineStickerLayerTests",
            exclude: portableOnly ? ["PeerInfoSpawnEmojiPatternMacTests.swift"] : []),
    ] + windowsSupportTargets
)

if portableOnly && Context.environment["TELEGRAM_ENGINE"]?.isEmpty != false {
package.platforms = nil
package.products = ["InlineStickers", "InlineStickersShare"].map { .library(name: $0, targets: [$0]) }
package.dependencies = ["SharedCore", "TelegramContext"].map { .package(name: $0, path: "../" + $0) }
package.targets = [inlineStickersShare, inlineStickers, inlineStickersTests] + windowsSupportTargets
}
