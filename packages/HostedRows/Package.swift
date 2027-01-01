// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "HostedRows",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "HostedRows", targets: ["HostedRows"])],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"), .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ],
    targets: [
        .target(
            name: "HostedRows",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
            ],
            path: "Sources/HostedRows",
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "HostedRowsTests",
            dependencies: [
                "HostedRows",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "UITestSupport", package: "TelegramUtils"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
    ]
)
