// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "InputDataUI",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "InputDataUI", targets: ["InputDataUI"])],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "SelectorValues", path: "../SelectorValues"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ],
    targets: [
        .target(name: "InputDataUI", dependencies: [
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "AppAnalytics", package: "AppAnalytics"),
            .product(name: "SelectorValues", package: "SelectorValues"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomUI", package: "Loom"),
        ], exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "InputDataUITests", dependencies: [
            "InputDataUI",
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "rnoise", package: "rnoise"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
        ])
    ]
)
