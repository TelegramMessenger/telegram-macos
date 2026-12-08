// swift-tools-version:5.9

import PackageDescription

let deps: [String: String] = [:]

let package = Package(
    name: "WebAppUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "WebAppUI", targets: ["WebAppUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
        .package(name: "LockdownMode", path: "../LockdownMode"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "AlertsUI", path: "../AlertsUI"),
        .package(name: "LocalAnimations", path: "../LocalAnimations"),
        .package(name: "FilePanels", path: "../FilePanels"),
        .package(name: "TelegramLinks", path: "../TelegramLinks"),
        .package(name: "PremiumStatusUI", path: "../PremiumStatusUI"),
        .package(name: "SystemPermissions", path: "../SystemPermissions"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "ShortPeerRow", path: "../ShortPeerRow"),
        .package(name: "HTMLBubbles", path: "../HTMLBubbles"),
        .package(name: "HostedRows", path: "../HostedRows"),
    ],
    targets: [
        .target(
            name: "WebAppUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LockdownMode", package: "LockdownMode", condition: nil),
                .product(name: "TelegramMedia", package: "TelegramMedia", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "AlertsUI", package: "AlertsUI", condition: nil),
                .product(name: "LocalAnimations", package: "LocalAnimations", condition: nil),
                .product(name: "FilePanels", package: "FilePanels", condition: nil),
                .product(name: "TelegramLinks", package: "TelegramLinks", condition: nil),
                .product(name: "PremiumStatusUI", package: "PremiumStatusUI", condition: nil),
                .product(name: "SystemPermissions", package: "SystemPermissions", condition: nil),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
                .product(name: "ShortPeerRow", package: "ShortPeerRow"),
                .product(name: "HTMLBubbles", package: "HTMLBubbles"),
                .product(name: "HostedRows", package: "HostedRows"),
            ],
            path: "Sources/WebAppUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "WebAppUITests",
            dependencies: [
                "WebAppUI",
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "rnoise", package: "rnoise"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
            ],
            path: "Tests/WebAppUITests"),
    ]
)
