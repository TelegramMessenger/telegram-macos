// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "WalletUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "WalletUI", targets: ["WalletUI"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "HiddenChats", path: "../HiddenChats"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "GeneralRows", path: "../GeneralRows"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "WalletContext", path: "../../submodules/telegram-ios/submodules/WalletContext"),
        .package(name: "SceneEffects", path: "../SceneEffects"),
        .package(name: "MetalEngine", path: "../../submodules/telegram-ios/submodules/MetalEngine"),
        .package(name: "QRCodeUtils", path: "../QRCodeUtils"),
        .package(name: "UniqueGiftRenderer", path: "../UniqueGiftRenderer"),
        .package(name: "UniqueGiftBackground", path: "../UniqueGiftBackground"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "WidgetSandbox", path: "../../third-party/widget-sandbox"),
        .package(name: "WalletEngine", path: "../WalletEngine"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ],
    targets: [
        .target(
            name: "WalletUI",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "HiddenChats", package: "HiddenChats", condition: nil),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "GeneralRows", package: "GeneralRows", condition: nil),
                .product(name: "TelegramMedia", package: "TelegramMedia"),
                .product(name: "WalletContext", package: "WalletContext", condition: nil),
                .product(name: "WalletEngineFFI", package: "WalletEngine"),
                .product(name: "SceneEffects", package: "SceneEffects", condition: nil),
                .product(name: "MetalEngine", package: "MetalEngine", condition: nil),
                .product(name: "QRCodeUtils", package: "QRCodeUtils", condition: nil),
                .product(name: "UniqueGiftRenderer", package: "UniqueGiftRenderer", condition: nil),
                .product(name: "UniqueGiftBackground", package: "UniqueGiftBackground"),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
            ],
            path: "Sources/WalletUI",
            resources: [.copy("Resources/ChatListNoResults.tgs"), .copy("Resources/GramDiamondLight.tgs"), .copy("Resources/WalletCommentLock.tgs"), .copy("Resources/WalletTransactionKey.pdf"), .copy("Resources/WalletTransactionKeyLarge.pdf"), .copy("Resources/WalletAddressInfo.pdf")]),
        .testTarget(name: "WalletUITests", dependencies: ["WalletUI", .product(name: "SharedCore", package: "SharedCore"), .product(name: "SceneEffects", package: "SceneEffects"), .product(name: "WalletContext", package: "WalletContext"), .product(name: "WidgetSandbox", package: "WidgetSandbox"), .product(name: "WalletEngineFFI", package: "WalletEngine"), .product(name: "rnoise", package: "rnoise")]),
    ]
)
