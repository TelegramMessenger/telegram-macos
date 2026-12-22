// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "InputDataUI",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "InputDataUI", targets: ["InputDataUI"])],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "InputView", path: "../InputView"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ],
    targets: [
        .target(name: "InputDataUI", dependencies: [
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "AppAnalytics", package: "AppAnalytics"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomNavigation", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "LoomAppKit", package: "LoomAppKit"),
        ], exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "InputDataUITests", dependencies: [
            "InputDataUI",
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomTools", package: "Loom"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "LoomTelegram", package: "LoomTelegram"), .product(name: "LoomAppKit", package: "LoomAppKit"),
        ])
    ]
)
