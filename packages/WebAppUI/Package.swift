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
        .package(name: "FeatureNavigation", path: "../FeatureNavigation"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
        .package(name: "LockdownMode", path: "../LockdownMode"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "ModalAlerts", path: "../ModalAlerts"),
        .package(name: "LockdownDialogs", path: "../LockdownDialogs"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
    ],
    targets: [
        .target(
            name: "WebAppUI",
            dependencies: [
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LockdownMode", package: "LockdownMode", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "ModalAlerts", package: "ModalAlerts", condition: nil),
                .product(name: "LockdownDialogs", package: "LockdownDialogs", condition: nil),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
            ],
            path: "Sources/WebAppUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "WebAppUITests",
            dependencies: [
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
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
