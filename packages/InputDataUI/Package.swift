// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "InputDataUI",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "InputDataUI", targets: ["InputDataUI"])],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "GeneralRows", path: "../GeneralRows"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "SecureIdUtils", path: "../SecureIdUtils"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "TGModernGrowingTextView", path: "../TGModernGrowingTextView"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ],
    targets: [
        .target(name: "InputDataUI", dependencies: [
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "GeneralRows", package: "GeneralRows"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
            .product(name: "SecureIdUtils", package: "SecureIdUtils"),
            .product(name: "TGModernGrowingTextView", package: "TGModernGrowingTextView"),
            .product(name: "AppAnalytics", package: "AppAnalytics"),
        ]),
        .testTarget(name: "InputDataUITests", dependencies: [
            "InputDataUI",
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "GeneralRows", package: "GeneralRows"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "rnoise", package: "rnoise"),
            .product(name: "TGModernGrowingTextView", package: "TGModernGrowingTextView"),
        ])
    ]
)
