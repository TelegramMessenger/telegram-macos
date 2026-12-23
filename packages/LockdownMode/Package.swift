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
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ],
    targets: [
        .target(name: "LockdownMode", dependencies: [.product(name: "PlatformServices", package: "PlatformServices")]),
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
                .product(name: "TelegramUtils", package: "TelegramUtils"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ],
            path: "Sources/LockdownDialogs",
            resources: [.copy("Resources/LockdownWarning.tgs")]),
        .testTarget(name: "LockdownModeTests", dependencies: ["LockdownMode", .product(name: "PlatformMac", package: "PlatformMac")]),
        .testTarget(
            name: "LockdownDialogsTests",
            dependencies: [
                "LockdownDialogs",
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ],
            path: "Tests/LockdownDialogsTests"),
    ]
)
