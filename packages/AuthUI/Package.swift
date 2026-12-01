// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "AuthUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AuthUI", targets: ["AuthUI"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "TelegramMediaUtils", path: "../TelegramMediaUtils"),
        .package(name: "QRCodeUtils", path: "../QRCodeUtils"),
        .package(name: "InputTextView", path: "../InputTextView"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "GeneralRows", path: "../GeneralRows"),
        .package(name: "FilePanels", path: "../FilePanels"),
        .package(name: "PhoneNumberUtils", path: "../PhoneNumberUtils"),
        .package(name: "PhoneInputUI", path: "../PhoneInputUI"),
        .package(name: "LocalAnimations", path: "../LocalAnimations"),
        .package(name: "AlertsUI", path: "../AlertsUI"),
        .package(name: "AvatarUI", path: "../AvatarUI"),
        .package(name: "ProxyUtils", path: "../ProxyUtils"),
        .package(name: "ProxyUI", path: "../ProxyUI"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ],
    targets: [
        .target(
            name: "AuthUI",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramMedia", package: "TelegramMedia", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "TelegramMediaUtils", package: "TelegramMediaUtils", condition: nil),
                .product(name: "QRCodeUtils", package: "QRCodeUtils", condition: nil),
                .product(name: "InputTextView", package: "InputTextView", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "GeneralRows", package: "GeneralRows", condition: nil),
                .product(name: "FilePanels", package: "FilePanels", condition: nil),
                .product(name: "PhoneNumberUtils", package: "PhoneNumberUtils", condition: nil),
                .product(name: "PhoneInputUI", package: "PhoneInputUI", condition: nil),
                .product(name: "LocalAnimations", package: "LocalAnimations", condition: nil),
                .product(name: "AlertsUI", package: "AlertsUI", condition: nil),
                .product(name: "AvatarUI", package: "AvatarUI", condition: nil),
                .product(name: "ProxyUtils", package: "ProxyUtils", condition: nil),
                .product(name: "ProxyUI", package: "ProxyUI", condition: nil),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
            ],
            path: "Sources/AuthUI"),
        .testTarget(
            name: "AuthUITests",
            dependencies: [
                "AuthUI",
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "GeneralRows", package: "GeneralRows", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/AuthUITests"),
    ]
)
