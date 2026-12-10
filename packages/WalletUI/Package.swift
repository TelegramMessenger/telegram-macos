// swift-tools-version:5.9

import PackageDescription
import Foundation

let benchSettings: [SwiftSetting] = ProcessInfo.processInfo.environment["LOOM_BENCH"] == "1" ? [.define("LOOM_BENCH")] : []

let package = Package(
    name: "WalletUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "WalletUI", targets: ["WalletUI"]),
    ],
    dependencies: [
        .package(name: "FeatureNavigation", path: "../FeatureNavigation"),
        .package(name: "HiddenChatHooks", path: "../HiddenChatHooks"),
        .package(name: "PeerAvatarHooks", path: "../PeerAvatarHooks"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "ModalAlerts", path: "../ModalAlerts"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "WalletContext", path: "../../submodules/telegram-ios/submodules/WalletContext"),
        .package(name: "SceneEffects", path: "../SceneEffects"),
        .package(name: "MetalEngine", path: "../../submodules/telegram-ios/submodules/MetalEngine"),
        .package(name: "QRCodeUtils", path: "../QRCodeUtils"),
        .package(name: "UniqueGiftRenderer", path: "../UniqueGiftRenderer"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "WidgetSandbox", path: "../../third-party/widget-sandbox"),
        .package(name: "WalletEngine", path: "../WalletEngine"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ],
    targets: [
        .target(
            name: "WalletUI",
            dependencies: [
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                .product(name: "HiddenChatHooks", package: "HiddenChatHooks"),
                .product(name: "PeerAvatarHooks", package: "PeerAvatarHooks"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "ModalAlerts", package: "ModalAlerts"),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "WalletContext", package: "WalletContext", condition: nil),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
                .product(name: "WalletEngineFFI", package: "WalletEngine"),
                .product(name: "SceneEffects", package: "SceneEffects", condition: nil),
                .product(name: "MetalEngine", package: "MetalEngine", condition: nil),
                .product(name: "QRCodeUtils", package: "QRCodeUtils", condition: nil),
                .product(name: "UniqueGiftRenderer", package: "UniqueGiftRenderer", condition: nil),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ],
            path: "Sources/WalletUI",
            exclude: ["Loom"], resources: [.copy("Resources/ChatListNoResults.tgs"), .copy("Resources/GramDiamondLight.tgs"), .copy("Resources/WalletCommentLock.tgs"), .copy("Resources/WalletTransactionKey.pdf"), .copy("Resources/WalletTransactionKeyLarge.pdf"), .copy("Resources/WalletAddressInfo.pdf"), .copy("Resources/WalletStakingEarnings.pdf"), .copy("Resources/WalletStakingOk.tgs"), .copy("Resources/WalletStakingWithdrawal.pdf")],
            swiftSettings: benchSettings, plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "WalletUITests", dependencies: ["WalletUI", .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomTelegram", package: "LoomTelegram"), .product(name: "LoomUI", package: "Loom"), .product(name: "SharedCore", package: "SharedCore"), .product(name: "TelegramContext", package: "TelegramContext"), .product(name: "SceneEffects", package: "SceneEffects"), .product(name: "WalletContext", package: "WalletContext"), .product(name: "WidgetSandbox", package: "WidgetSandbox"), .product(name: "WalletEngineFFI", package: "WalletEngine"), .product(name: "rnoise", package: "rnoise")]),
    ]
)
