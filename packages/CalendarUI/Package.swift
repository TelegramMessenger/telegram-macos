// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "CalendarUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "CalendarUI", targets: ["CalendarUI"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "GeneralRows", path: "../GeneralRows"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramMediaUtils", path: "../TelegramMediaUtils"),
        .package(name: "AlertsUI", path: "../AlertsUI"),
    ],
    targets: [
        .target(
            name: "CalendarUI",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "GeneralRows", package: "GeneralRows", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramMediaUtils", package: "TelegramMediaUtils"),
                .product(name: "AlertsUI", package: "AlertsUI"),
            ],
            path: "Sources/CalendarUI"),
    ]
)
