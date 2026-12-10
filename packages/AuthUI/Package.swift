// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "AuthUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AuthUI", targets: ["AuthUI"]),
    ],
    dependencies: [
        .package(name: "FilePanelHooks", path: "../FilePanelHooks"),
        .package(name: "PeerAvatarHooks", path: "../PeerAvatarHooks"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(path: "../ApiCredentials"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "QRCodeUtils", path: "../QRCodeUtils"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "PhoneNumberUtils", path: "../PhoneNumberUtils"),
        .package(name: "PhoneInputComponents", path: "../PhoneInputComponents"),
        .package(name: "BasicAlerts", path: "../BasicAlerts"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ],
    targets: [
        .target(
            name: "AuthUI",
            dependencies: [
                .product(name: "FilePanelHooks", package: "FilePanelHooks"),
                .product(name: "PeerAvatarHooks", package: "PeerAvatarHooks"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "ApiCredentials", package: "ApiCredentials"),
                .product(name: "LottiePlayer", package: "LottiePlayer", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "QRCodeUtils", package: "QRCodeUtils", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PhoneNumberUtils", package: "PhoneNumberUtils", condition: nil),
                .product(name: "PhoneInputComponents", package: "PhoneInputComponents"),
                .product(name: "BasicAlerts", package: "BasicAlerts", condition: nil),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
            ],
            path: "Sources/AuthUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "AuthUITests",
            dependencies: [
                "AuthUI",
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "rnoise", package: "rnoise"),
                .product(name: "PhoneInputComponents", package: "PhoneInputComponents"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ],
            path: "Tests/AuthUITests"),
    ]
)
