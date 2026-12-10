// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "LockdownDialogs",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LockdownDialogs", targets: ["LockdownDialogs"]),
    ],
    dependencies: [
        .package(path: "../AlertsUI"),
        .package(path: "../BasicAlerts"),
        .package(path: "../InputDataUI"),
        .package(path: "../LockdownChatAuth"),
        .package(path: "../LockdownMode"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(path: "../SharedCore"),
        .package(path: "../TelegramContext"),
        .package(path: "../TelegramTheme"),
        .package(path: "../TelegramUtils"),
    ],
    targets: [
        .target(name: "LockdownDialogs", dependencies: [
            "BasicAlerts",
            "InputDataUI",
            "LockdownChatAuth",
            "LockdownMode",
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomUI", package: "Loom"),
            "SharedCore",
            "TelegramContext",
            "TelegramTheme",
            "TelegramUtils",
        ], resources: [.copy("Resources/LockdownWarning.tgs")]),
        .testTarget(
            name: "LockdownDialogsTests",
            dependencies: [
                "LockdownDialogs",
                .product(name: "AlertsUI", package: "AlertsUI"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
            ]),
    ]
)
