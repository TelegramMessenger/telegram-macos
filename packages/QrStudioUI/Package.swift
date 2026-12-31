// swift-tools-version:5.9

import Foundation
import PackageDescription

let loom: Package.Dependency = .package(name: "Loom", path: "../Loom")
let model: [Target] = [
    .target(name: "QrStudioModel", dependencies: [.product(name: "LoomGeometry", package: "Loom")]),
    .testTarget(name: "QrStudioModelTests", dependencies: ["QrStudioModel"]),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let macOnlyTests = [
    "QrStudioBackgroundStageAnimationTests.swift", "QrStudioCodeTracksTests.swift", "QrStudioExportSceneMacTests.swift", "QrStudioRevealDiscTests.swift",
]
let hostLibrary = Context.environment["LOOM_HOST_LIBRARY"] ?? Context.packageDirectory + "/../Loom/Devkit/gpui/target/release"
let drawsPictures = portableOnly && ["libloom_gpui.so", "libloom_gpui.dylib", "loom_gpui.lib"].contains { FileManager.default.fileExists(atPath: hostLibrary + "/" + $0) }
let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false
let package: Package
if !portableOnly || hasEngine {
let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramTheme", "../TelegramTheme"),
    ("LottiePlayer", "../LottiePlayer"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramRust", "../TelegramRust"),
    ("UniqueGiftBackground", "../UniqueGiftBackground"),
    ("PlatformServices", "../PlatformServices"),
]

package = Package(
    name: "QrStudioUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "QrStudioUI", targets: ["QrStudioUI"]),
    ],
    dependencies: [
        loom,
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
    ] + (drawsPictures ? [.package(name: "LoomDesktop", path: "../Loom/Devkit/desktop")] : []) + deps.map { .package(name: $0.0, path: $0.1) },
    targets: model + [
        .target(
            name: "QrStudioUI",
            dependencies: [
                "QrStudioModel",
                .product(name: "LoomApp", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/QrStudioUI",
            exclude: ["Loom"], resources: [.copy("Resources/QrStudioNoGifts.tgs")], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "QrStudioUITests", dependencies: [
            "QrStudioUI",
            .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "PlatformServices", package: "PlatformServices"),
        ] + (drawsPictures ? [.product(name: "LoomDesktopHost", package: "LoomDesktop"), .product(name: "LoomRenderer", package: "Loom")] : []),
        exclude: portableOnly ? macOnlyTests : [], swiftSettings: portableOnly ? [.define(drawsPictures ? "DRAWS_PICTURES" : "SKIPS_PICTURES")] : []),
    ]
)
} else {
package = Package(name: "QrStudioUI", dependencies: [loom], targets: model)
}
