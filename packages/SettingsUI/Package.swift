// swift-tools-version:5.9

import PackageDescription
import Foundation

let benchSettings: [SwiftSetting] = ProcessInfo.processInfo.environment["LOOM_BENCH"] == "1" ? [.define("LOOM_BENCH")] : []

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("AlertsUI", "../AlertsUI"),
    ("AssistantStudio", "../AssistantStudio"),
    ("LoomPlugins", "../LoomPlugins"),
    ("LoomCompilerXPC", "../LoomCompilerXPC"),
    ("SharedCore", "../SharedCore"),
    ("HiddenChats", "../HiddenChats"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("EDSunriseSet", "../EDSunriseSet"),
    ("FilePanels", "../FilePanels"),
    ("InputDataUI", "../InputDataUI"),
    ("LockdownMode", "../LockdownMode"),
    ("LocalAgent", "../LocalAgent"),
    ("LocalAnimations", "../LocalAnimations"),
    ("PhoneNumberUtils", "../PhoneNumberUtils"),
    ("PremiumStatusUI", "../PremiumStatusUI"),
    ("ProxyUtils", "../ProxyUtils"),
    ("Reactions", "../Reactions"),
    ("SceneEffects", "../SceneEffects"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("SelectPeersUI", "../SelectPeersUI"),
    ("TelegramContext", "../TelegramContext"),
    ("InlineStickers", "../InlineStickers"),
    ("TelegramLinks", "../TelegramLinks"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramUtils", "../TelegramUtils"),
    ("WallpaperUI", "../WallpaperUI"),
    ("SystemPermissions", "../SystemPermissions"),
    ("Translate", "../Translate"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
]

let package = Package(
    name: "SettingsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "SettingsUI", targets: ["SettingsUI"]),
        .library(name: "AccountResetSupport", targets: ["AccountResetSupport"]),
    ],
    dependencies: [
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "SettingsUI",
            dependencies: [
                "AccountResetSupport",
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTools", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/SettingsUI",
            exclude: ["Loom"],
            swiftSettings: benchSettings, plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .target(
            name: "AccountResetSupport",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/AccountResetSupport"),
        .testTarget(
            name: "SettingsUIAccountResetTests",
            dependencies: [
                "SettingsUI",
                "AccountResetSupport",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "rnoise", package: "rnoise"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "LoomCore", package: "Loom"),
            ],
            path: "Tests/SettingsUIAccountResetTests"),
    ]
)
