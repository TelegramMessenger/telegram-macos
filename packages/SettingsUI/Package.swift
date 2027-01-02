// swift-tools-version:5.9

import Foundation
import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let toolsGallery: [Target.Dependency] = portableOnly ? [.product(name: "LoomToolsGallery", package: "Loom")] : []
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let platformServices: Package.Dependency = .package(name: "PlatformServices", path: "../PlatformServices")
let dataUsageRules: [Target] = [
    .target(name: "DataUsageRules", dependencies: [.product(name: "PlatformServices", package: "PlatformServices")]),
    .testTarget(name: "DataUsageRulesTests", dependencies: ["DataUsageRules", .product(name: "PlatformServices", package: "PlatformServices")]),
]
let package: Package
if portableOnly && engine.isEmpty {
package = Package(
    name: "SettingsUI",
    dependencies: [platformServices, .package(path: "../Strings"), .package(name: "TelegramRust", path: "../TelegramRust")],
    targets: dataUsageRules + [
        .target(name: "SettingsState", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
        .testTarget(name: "SettingsStateTests", dependencies: ["SettingsState"]),
        .target(name: "SettingsUI", dependencies: ["SettingsState", .product(name: "Strings", package: "Strings")],
                path: "Sources/SettingsUI", exclude: ["Loom"], sources: ["SearchRouting"]),
        .testTarget(name: "SettingsUIAccountResetTests", dependencies: ["SettingsUI"],
                    path: "Tests/SettingsUIAccountResetTests/SearchRouting"),
    ]
)
} else {
let rules: [Target.Dependency] = [
    .product(name: "LoomApp", package: "Loom"),
    .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
    .product(name: "SharedCore", package: "SharedCore")
] + (portableOnly ? ["ClientNative", "NetworkPrimitives", "WebProxyTransport"].map { .product(name: $0, package: "TelegramEngine") } : [])
let otherPlatforms = portableOnly ? [] : ["Portable"]
let enginePackage: [Package.Dependency] = portableOnly ? [.package(name: "TelegramEngine", path: engine)] : []
let macOnly = portableOnly ? [] : ["InputTextView", "LoomAppKit"]
let hostLibrary = Context.environment["LOOM_HOST_LIBRARY"] ?? Context.packageDirectory + "/../Loom/Devkit/gpui/target/release"
let drawsPictures = portableOnly && ["libloom_gpui.so", "libloom_gpui.dylib", "loom_gpui.lib"].contains { FileManager.default.fileExists(atPath: hostLibrary + "/" + $0) }
let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("AssistantStudio", "../AssistantStudio"),
    ("LoomTelegramAPI", "../LoomTelegramAPI"),
    ("LoomPlugins", "../LoomPlugins"),
    ("LoomCompilerXPC", "../LoomCompilerXPC"),
    ("SharedCore", "../SharedCore"),
    ("ApiCredentials", "../ApiCredentials"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("LottiePlayer", "../LottiePlayer"),
    ("TelegramLinks", "../TelegramLinks"),
    ("InputDataUI", "../InputDataUI"),
    ("LockdownMode", "../LockdownMode"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramUtils", "../TelegramUtils"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("HiddenChats", "../HiddenChats"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
]

package = Package(
    name: "SettingsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "SettingsUI", targets: ["SettingsUI"]),
        .library(name: "AccountResetSupport", targets: ["AccountResetSupport"]),
    ],
    dependencies: [
        .package(name: "LoomStore", path: "../LoomStore"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        platformServices,
        .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
        .package(name: "OnDeviceSpeech", path: "../OnDeviceSpeech"), .package(name: "InputView", path: "../InputView"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ] + (drawsPictures ? [.package(name: "LoomDesktop", path: "../Loom/Devkit/desktop")] : []) + enginePackage + macOnly.map { .package(name: $0, path: "../" + $0) } + deps.map { .package(name: $0.0, path: $0.1) },
    targets: dataUsageRules + [
        .target(name: "SettingsRules", dependencies: rules + ["SettingsState"], exclude: otherPlatforms, swiftSettings: portableOnly ? [.define("ENGINE_PROXY_CHECK")] : []),
        .testTarget(name: "SettingsRulesTests", dependencies: rules + ["SettingsRules"], exclude: otherPlatforms),
        .target(name: "SettingsState", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
        .testTarget(name: "SettingsStateTests", dependencies: ["SettingsState"]),
        .target(
            name: "SettingsUI",
            dependencies: [
                "DataUsageRules",
                .product(name: "MessageTypes", package: "ChatModeTypes"),
                .product(name: "OnDeviceSpeech", package: "OnDeviceSpeech"),
                .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"), .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
                .product(name: "LockdownDialogs", package: "LockdownMode"),
                .product(name: "TranslationLanguages", package: "OnDeviceSpeech"), .product(name: "ChatInputText", package: "InputView"), .product(name: "TelegramRust", package: "TelegramRust"),
                "AccountResetSupport", "SettingsRules", "SettingsState",
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomApp", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomNavigation", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTools", package: "Loom"), .product(name: "LoomUpdates", package: "LoomStore"),
                .product(name: "LoomAssetClient", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "LoomDeveloperClient", package: "LoomStore"),
                .product(name: "LoomDeveloperBridge", package: "LoomStore"), .product(name: "PlatformServices", package: "PlatformServices"),
            ] + toolsGallery + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/SettingsUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .target(
            name: "AccountResetSupport",
            dependencies: [
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/AccountResetSupport"),
        .testTarget(
            name: "SettingsUIAccountResetTests",
            dependencies: [
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTools", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                "AccountResetSupport", "SettingsRules", "SettingsUI", .product(name: "AccountTestSupport", package: "TelegramContext"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "LoomPlugins", package: "LoomPlugins"),
                .product(name: "LoomStore", package: "LoomStore"),
                .product(name: "AssistantStudio", package: "AssistantStudio"),
                .product(name: "LoomDeveloperBridge", package: "LoomStore"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "ChatInputText", package: "InputView"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "ThemeTestSupport", package: "TelegramTheme"), .product(name: "UITestSupport", package: "TelegramUtils"),
                .product(name: "LoomApp", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
                .product(name: "LoomCompilerServer", package: "LoomCompilerXPC"),
            ] + macOnly.map { .product(name: $0, package: $0) } + (drawsPictures ? [.product(name: "LoomDesktopHost", package: "LoomDesktop"), .product(name: "LoomRenderer", package: "Loom")] : []),
            path: "Tests/SettingsUIAccountResetTests",
            exclude: portableOnly ? ["BirthdayFocusTests.swift", "QrStudio/QrStudioExportSceneMacTests.swift"] : [],
            swiftSettings: portableOnly ? [.define(drawsPictures ? "DRAWS_PICTURES" : "SKIPS_PICTURES")] : [],
            linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]),
    ]
)
}
