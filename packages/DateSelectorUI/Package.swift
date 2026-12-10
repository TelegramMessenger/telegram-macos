// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "DateSelectorUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "DateSelectorUI", targets: ["DateSelectorUI"]),
    ],
    dependencies: [
        .package(name: "FeatureNavigation", path: "../FeatureNavigation"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(path: "../CalendarUtils"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ],
    targets: [
        .target(
            name: "DateSelectorUI",
            dependencies: [
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "CalendarUtils", package: "CalendarUtils"),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/DateSelectorUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "DateSelectorUITests", dependencies: ["DateSelectorUI", .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "SharedCore", package: "SharedCore")]),
    ]
)
