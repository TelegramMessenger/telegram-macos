// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "ProxyUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ProxyUI", targets: ["ProxyUI"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "ModalAlerts", path: "../ModalAlerts"),
        .package(name: "ProxyUtils", path: "../ProxyUtils"),
        .package(name: "QRCodeUtils", path: "../QRCodeUtils"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ],
    targets: [
        .target(
            name: "ProxyUI",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "ModalAlerts", package: "ModalAlerts", condition: nil),
                .product(name: "ProxyUtils", package: "ProxyUtils", condition: nil),
                .product(name: "QRCodeUtils", package: "QRCodeUtils", condition: nil),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ],
            path: "Sources/ProxyUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "ProxyUITests",
            dependencies: [
                "ProxyUI",
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
            ]),
    ]
)
