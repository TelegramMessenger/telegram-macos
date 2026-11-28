// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "AlertsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AlertsUI", targets: ["AlertsUI"]),
    ],
    dependencies: [
        .package(name: "DustLayer", path: "../DustLayer"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LockdownMode", path: "../LockdownMode"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "LocalAnimations", path: "../LocalAnimations"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "GeneralRows", path: "../GeneralRows"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "PremiumStatusUI", path: "../PremiumStatusUI"),
        .package(name: "AvatarUI", path: "../AvatarUI"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
    ],
    targets: [
        .target(
            name: "AlertsUI",
            dependencies: [
                .product(name: "RadialDust", package: "DustLayer"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LockdownMode", package: "LockdownMode", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramMedia", package: "TelegramMedia", condition: nil),
                .product(name: "LocalAnimations", package: "LocalAnimations"),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "GeneralRows", package: "GeneralRows", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "PremiumStatusUI", package: "PremiumStatusUI", condition: nil),
                .product(name: "AvatarUI", package: "AvatarUI", condition: nil),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
            ],
            path: "Sources/AlertsUI",
            resources: [.copy("Resources/LockdownWarning.tgs")]),
    ]
)
