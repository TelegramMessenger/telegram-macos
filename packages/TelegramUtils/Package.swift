// swift-tools-version:5.5

import PackageDescription

let common: [Target.Dependency] = [
    .product(name: "SharedCore", package: "SharedCore"),
]

let package = Package(
    name: "TelegramUtils",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PeerPresenceRefresh", targets: ["PeerPresenceRefresh"]),
        .library(name: "LocalizedDateFormatting", targets: ["LocalizedDateFormatting"]),
        .library(name: "RepliesPeerIds", targets: ["RepliesPeerIds"]),
        .library(name: "TelegramUtils", targets: ["TelegramUtils"]),
        .library(name: "TelegramUtilsShare", targets: ["TelegramUtilsShare"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "InputView", path: "../InputView"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ],
    targets: [
        .target(name: "PeerPresenceRefresh", dependencies: [.product(name: "SharedCore", package: "SharedCore")]),
        .target(name: "LocalizedDateFormatting", dependencies: [.product(name: "SharedCore", package: "SharedCore")]),
        .target(name: "RepliesPeerIds", dependencies: [.product(name: "SharedCore", package: "SharedCore")]),
        .target(
            name: "TelegramUtils",
            dependencies: common + [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                "LocalizedDateFormatting",
                "RepliesPeerIds",
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil), .product(name: "InputView", package: "InputView"),
            ],
            path: "Sources/TelegramUtils"),
        .target(
            name: "TelegramUtilsShare",
            dependencies: common + [
                "RepliesPeerIds",
                .product(name: "TelegramThemeShare", package: "TelegramTheme", condition: nil), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/TelegramUtilsShare",
            swiftSettings: [.define("SHARE")]),
        .testTarget(
            name: "TelegramUtilsTests",
            dependencies: ["TelegramUtils", "LocalizedDateFormatting", "PeerPresenceRefresh", .product(name: "SharedCore", package: "SharedCore"), .product(name: "LoomAppKit", package: "LoomAppKit"),
                           .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices")],
            path: "Tests/TelegramUtilsTests"),
    ]
)
