// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "AlertsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AlertsUI", targets: ["AlertsUI"]),
    ],
    dependencies: [
        .package(name: "BasicAlerts", path: "../BasicAlerts"),
        .package(name: "ModalAlerts", path: "../ModalAlerts"),
        .package(name: "NoticeModalChrome", path: "../NoticeModalChrome"),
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
            name: "AlertsUI",
            dependencies: [
                .product(name: "BasicAlerts", package: "BasicAlerts"),
                .product(name: "ModalAlerts", package: "ModalAlerts"),
                .product(name: "NoticeModalChrome", package: "NoticeModalChrome"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom")
            ],
            path: "Sources/AlertsUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "AlertsUITests",
            dependencies: [
                "AlertsUI",
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
            ]),
    ]
)
