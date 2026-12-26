// swift-tools-version:5.9

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let hasWallet = !portableOnly || String(decoding: FileManager.default.contents(atPath: engine + "/Package.swift") ?? Data(), as: UTF8.self).contains("let hasWalletEngine = true")
let wallet = portableOnly ? "TelegramEngine" : "WalletContext"
let walletPackage: Package.Dependency = portableOnly ? .package(name: "TelegramEngine", path: engine)
    : .package(name: "WalletContext", path: "../../submodules/telegram-ios/submodules/WalletContext")

let package: Package
if hasWallet {
package = Package(
    name: "WalletUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "WalletUI", targets: ["WalletUI"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "FeatureNavigation", path: "../FeatureNavigation"),
        .package(name: "HiddenChats", path: "../HiddenChats"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        walletPackage,
        .package(name: "SceneEffects", path: "../SceneEffects"),
        .package(name: "UniqueGiftBackground", path: "../UniqueGiftBackground"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "WidgetSandbox", path: "../../third-party/widget-sandbox"),
        .package(name: "WalletEngine", path: "../WalletEngine"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
    ],
    targets: [
        .target(name: "WalletRules"),
        .testTarget(name: "WalletRulesTests", dependencies: ["WalletRules"]),
        .target(
            name: "WalletUI",
            dependencies: [
                "WalletRules",
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                .product(name: "HiddenChats", package: "HiddenChats"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "WalletContext", package: wallet, condition: nil),
                .product(name: "WalletEngineFFI", package: "WalletEngine"),
                .product(name: "SceneEffects", package: "SceneEffects", condition: nil),
                .product(name: "UniqueGiftBackground", package: "UniqueGiftBackground", condition: nil),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"), .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            ],
            path: "Sources/WalletUI",
            exclude: ["Loom"], resources: [.copy("Resources/ChatListNoResults.tgs"), .copy("Resources/GramDiamondLight.tgs"), .copy("Resources/WalletCommentLock.tgs"), .copy("Resources/WalletTransactionKey.pdf"), .copy("Resources/WalletTransactionKeyLarge.pdf"), .copy("Resources/WalletAddressInfo.pdf"), .copy("Resources/WalletStakingEarnings.pdf"), .copy("Resources/WalletStakingOk.tgs"), .copy("Resources/WalletStakingWithdrawal.pdf"), .copy("Resources/WalletCardBrush.png"), .copy("Resources/WalletCardGlyph.png")], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "WalletUITests", dependencies: ["WalletUI", "WalletRules", .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"), .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"), .product(name: "AccountTestSupport", package: "TelegramContext"), .product(name: "ContextTestSupport", package: "TelegramContext"), .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomTelegram", package: "LoomTelegram"), .product(name: "LoomUI", package: "Loom"), .product(name: "SharedCore", package: "SharedCore"), .product(name: "TelegramContext", package: "TelegramContext"), .product(name: "WalletContext", package: wallet), .product(name: "WidgetSandbox", package: "WidgetSandbox"), .product(name: "WalletEngineFFI", package: "WalletEngine")]),
    ]
)
} else {
package = Package(name: "WalletUI", targets: [
    .target(name: "WalletUI", path: "Sources/WalletUI/Portable"),
    .testTarget(name: "WalletUITests", dependencies: ["WalletUI"], path: "Tests/WalletUITests/Portable"),
    .target(name: "WalletRules"),
    .testTarget(name: "WalletRulesTests", dependencies: ["WalletRules"]),
])
}
