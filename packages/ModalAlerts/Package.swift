// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "ModalAlerts",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ModalAlerts", targets: ["ModalAlerts"]),
    ],
    dependencies: [
        .package(name: "BasicAlerts", path: "../BasicAlerts"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
    ],
    targets: [
        .target(
            name: "ModalAlerts",
            dependencies: [
                .product(name: "BasicAlerts", package: "BasicAlerts"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "InputDataUI", package: "InputDataUI"),
            ],
            path: "Sources/ModalAlerts"),
    ]
)
