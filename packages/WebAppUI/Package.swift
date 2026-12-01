// swift-tools-version:5.5

import PackageDescription

let deps: [String: String] = [:]

let package = Package(
    name: "WebAppUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "WebAppUI", targets: ["WebAppUI"]),
    ],
    dependencies: [
        .package(name: "DocumentXPC", path: "../DocumentXPC"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "HiddenChats", path: "../HiddenChats"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
        .package(name: "LockdownMode", path: "../LockdownMode"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "TelegramMediaUtils", path: "../TelegramMediaUtils"),
        .package(name: "GeneralRows", path: "../GeneralRows"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "AvatarUI", path: "../AvatarUI"),
        .package(name: "AlertsUI", path: "../AlertsUI"),
        .package(name: "LocalAnimations", path: "../LocalAnimations"),
        .package(name: "FilePanels", path: "../FilePanels"),
        .package(name: "SelectPeersUI", path: "../SelectPeersUI"),
        .package(name: "TelegramLinks", path: "../TelegramLinks"),
        .package(name: "PremiumStatusUI", path: "../PremiumStatusUI"),
        .package(name: "SystemPermissions", path: "../SystemPermissions"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "InstantPageUI", path: "../InstantPageUI"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
    ],
    targets: [
        .target(
            name: "WebAppUI",
            dependencies: [
                .product(name: "DocumentXPC", package: "DocumentXPC"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "HiddenChats", package: "HiddenChats"),
                .product(name: "LockdownMode", package: "LockdownMode", condition: nil),
                .product(name: "TelegramMedia", package: "TelegramMedia", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "TelegramMediaUtils", package: "TelegramMediaUtils", condition: nil),
                .product(name: "GeneralRows", package: "GeneralRows", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "AvatarUI", package: "AvatarUI", condition: nil),
                .product(name: "AlertsUI", package: "AlertsUI", condition: nil),
                .product(name: "LocalAnimations", package: "LocalAnimations", condition: nil),
                .product(name: "FilePanels", package: "FilePanels", condition: nil),
                .product(name: "SelectPeersUI", package: "SelectPeersUI", condition: nil),
                .product(name: "TelegramLinks", package: "TelegramLinks", condition: nil),
                .product(name: "PremiumStatusUI", package: "PremiumStatusUI", condition: nil),
                .product(name: "SystemPermissions", package: "SystemPermissions", condition: nil),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
                .product(name: "InstantPageUI", package: "InstantPageUI", condition: nil),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
            ],
            path: "Sources/WebAppUI"),
        .testTarget(
            name: "WebAppUITests",
            dependencies: [
                "WebAppUI",
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/WebAppUITests"),
    ]
)
