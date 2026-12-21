// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "LockdownMode",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LockdownMode", targets: ["LockdownMode"]),
        .library(name: "LockdownDialogs", targets: ["LockdownDialogs"]),
    ],
    dependencies: [
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
    ],
    targets: [
        .target(name: "LockdownMode", dependencies: []),
        .target(
            name: "LockdownDialogs",
            dependencies: [
                "LockdownMode",
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
            ],
            path: "Sources/LockdownDialogs",
            resources: [.copy("Resources/LockdownWarning.tgs")]),
        .testTarget(name: "LockdownModeTests", dependencies: ["LockdownMode"]),
        .testTarget(
            name: "LockdownDialogsTests",
            dependencies: [
                "LockdownDialogs",
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
            ],
            path: "Tests/LockdownDialogsTests"),
    ]
)
