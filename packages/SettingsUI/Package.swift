// swift-tools-version:5.9

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let core = portableOnly ? ["ClientNative", "NetworkPrimitives", "Postbox", "SwiftSignalKit", "TelegramCore", "WebProxyTransport"] : ["SharedCore"]
let rules: [Target.Dependency] = [.product(name: "LoomCore", package: "Loom"), .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI")]
    + core.map { .product(name: $0, package: portableOnly ? "TelegramEngine" : $0) }
let rulesTargets: [Target] = portableOnly && engine.isEmpty ? [] : [
    .target(name: "SettingsRules", dependencies: rules + ["SettingsState"], exclude: portableOnly ? [] : ["Portable"]),
    .testTarget(name: "SettingsRulesTests", dependencies: rules + ["SettingsRules"], exclude: portableOnly ? [] : ["Portable"]),
]
let rulesPackages: [Package.Dependency] = engine.isEmpty ? [] : [.package(name: "TelegramEngine", path: engine), .package(path: "../Loom"), .package(path: "../LoomTelegram"), .package(path: "../LoomTelegramAPI")]
let catalogSources = engine.isEmpty ? [] : ["KeyboardShortcutsCatalog.swift"]
let catalogPackages: [Package.Dependency] = engine.isEmpty ? [] : ["InAppSettings", "InputDataUI", "PlatformServices"].map { .package(path: "../" + $0) }
let catalogDependencies: [Target.Dependency] = engine.isEmpty ? [] : [
    .product(name: "InAppSettings", package: "InAppSettings"), .product(name: "InputDataUI", package: "InputDataUI"),
    .product(name: "LoomCore", package: "Loom"), .product(name: "LoomTools", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
]
let package: Package
if portableOnly {
package = Package(
    name: "SettingsUI",
    products: ["SettingsState", "SettingsUI"].map { .library(name: $0, targets: [$0]) } + (engine.isEmpty ? [] : [.library(name: "SettingsRules", targets: ["SettingsRules"])]),
    dependencies: rulesPackages + catalogPackages + [.package(path: "../Strings")],
    targets: rulesTargets + [
        .target(name: "SettingsState"),
        .testTarget(name: "SettingsStateTests", dependencies: ["SettingsState"]),
        .target(name: "SettingsUI", dependencies: ["SettingsState", .product(name: "Strings", package: "Strings")] + catalogDependencies,
                path: "Sources/SettingsUI", exclude: ["Loom"], sources: ["SearchRouting"] + catalogSources,
                plugins: engine.isEmpty ? [] : [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "SettingsUIAccountResetTests", dependencies: ["SettingsUI"],
                    path: "Tests/SettingsUIAccountResetTests/SearchRouting"),
    ]
)
} else {
let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("AssistantStudio", "../AssistantStudio"),
    ("LoomTelegramAPI", "../LoomTelegramAPI"),
    ("LoomPlugins", "../LoomPlugins"),
    ("LoomCompilerXPC", "../LoomCompilerXPC"),
    ("SharedCore", "../SharedCore"),
    ("ApiCredentials", "../ApiCredentials"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("TelegramLinks", "../TelegramLinks"),
    ("InputDataUI", "../InputDataUI"),
    ("LockdownMode", "../LockdownMode"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramHelpers", "../TelegramHelpers"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("HiddenChats", "../HiddenChats"),
    ("HostedRows", "../HostedRows"),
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
        .package(name: "InputTextView", path: "../InputTextView"),
        .package(name: "LoomStore", path: "../LoomStore"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: rulesTargets + [
        .target(name: "SettingsState"),
        .testTarget(name: "SettingsStateTests", dependencies: ["SettingsState"]),
        .target(
            name: "SettingsUI",
            dependencies: [
                .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"), .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
                .product(name: "LockdownDialogs", package: "LockdownMode"),
                "AccountResetSupport", "SettingsRules", "SettingsState",
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTools", package: "Loom"),
                .product(name: "LoomAssetClient", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "LoomDeveloperClient", package: "LoomStore"),
                .product(name: "HiddenSpace", package: "HiddenChats"),
                .product(name: "LoomDeveloperBridge", package: "LoomStore"), .product(name: "PlatformServices", package: "PlatformServices"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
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
                .product(name: "LoomUI", package: "Loom"),
                "AccountResetSupport", "SettingsRules", "SettingsUI",
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "LoomPlugins", package: "LoomPlugins"),
                .product(name: "LoomStore", package: "LoomStore"),
                .product(name: "AssistantStudio", package: "AssistantStudio"),
                .product(name: "LoomDeveloperBridge", package: "LoomStore"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
                .product(name: "InputTextView", package: "InputTextView"),
                .product(name: "LoomCompilerServer", package: "LoomCompilerXPC"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ],
            path: "Tests/SettingsUIAccountResetTests"),
    ]
)
}
