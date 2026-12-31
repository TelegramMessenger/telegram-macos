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
        walletPackage,
        .package(name: "WidgetSandbox", path: "../../third-party/widget-sandbox"),
    ] + ["ChatCore", "TelegramLinks", "PlatformServices", "FeatureNavigation", "HiddenChats", "SharedCore", "AppAnalytics", "TelegramUtils", "InputDataUI", "TelegramTheme", "TelegramContext", "TelegramMediaImages", "ChatModeTypes", "LottiePlayer", "SceneEffects", "UniqueGiftBackground", "InlineStickerLayer", "WalletEngine", "Loom", "LoomTelegram", "LoomTelegramAPI", "TelegramCoreBackend", "TelegramRust"].map { .package(name: $0, path: "../" + $0) },
    targets: [
        .target(name: "WalletRules"),
        .testTarget(name: "WalletRulesTests", dependencies: ["WalletRules"]),
        .target(
            name: "WalletUI",
            dependencies: [
                "WalletRules",
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "WalletContext", package: wallet, condition: nil),
                .product(name: "WalletEngineFFI", package: "WalletEngine"),
                .product(name: "SceneEffects", package: "SceneEffects", condition: nil),
                .product(name: "UniqueGiftBackground", package: "UniqueGiftBackground", condition: nil),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"), .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
                .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
                .product(name: "TelegramRust", package: "TelegramRust"),
            ] + ["ChatCore", "TelegramLinks", "FeatureNavigation", "HiddenChats", "SharedCore", "TelegramUtils", "InputDataUI", "TelegramMediaImages", "ChatModeTypes", "LottiePlayer", "LoomTelegram"].map { .product(name: $0, package: $0) },
            path: "Sources/WalletUI",
            exclude: ["Loom"], resources: [.copy("Resources/ChatListNoResults.tgs"), .copy("Resources/GramDiamondLight.tgs"), .copy("Resources/WalletCommentLock.tgs"), .copy("Resources/WalletTransactionKey.pdf"), .copy("Resources/WalletTransactionKeyLarge.pdf"), .copy("Resources/WalletAddressInfo.pdf"), .copy("Resources/WalletStakingEarnings.pdf"), .copy("Resources/WalletStakingOk.tgs"), .copy("Resources/WalletStakingWithdrawal.pdf"), .copy("Resources/WalletCardBrush.png"), .copy("Resources/WalletCardGlyph.png")], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "WalletUITests", dependencies: ["WalletUI", "WalletRules", .product(name: "UITestSupport", package: "TelegramUtils"), .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"), .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"), .product(name: "AccountTestSupport", package: "TelegramContext"), .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomTelegram", package: "LoomTelegram"), .product(name: "LoomUI", package: "Loom"), .product(name: "SharedCore", package: "SharedCore"), .product(name: "TelegramContext", package: "TelegramContext"), .product(name: "WalletContext", package: wallet), .product(name: "WidgetSandbox", package: "WidgetSandbox"), .product(name: "WalletEngineFFI", package: "WalletEngine")]),
    ]
)
} else {
package = Package(name: "WalletUI", dependencies: [.package(name: "TelegramRust", path: "../TelegramRust")], targets: [
    .target(name: "WalletUI", dependencies: [.product(name: "LoomApp", package: "Loom"), .product(name: "TelegramRust", package: "TelegramRust")], path: "Sources/WalletUI/Portable"),
    .testTarget(name: "WalletUITests", dependencies: [.product(name: "LoomApp", package: "Loom"), "WalletUI"], path: "Tests/WalletUITests/Portable"),
    .target(name: "WalletRules"),
    .testTarget(name: "WalletRulesTests", dependencies: ["WalletRules"]),
])
}
