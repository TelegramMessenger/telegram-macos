// swift-tools-version:5.5

import PackageDescription

let common: [Target.Dependency] = [
    .product(name: "SharedCore", package: "SharedCore"),
    .product(name: "CalendarUtils", package: "CalendarUtils"),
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
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(path: "../CalendarUtils"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
    ],
    targets: [
        .target(name: "PeerPresenceRefresh", dependencies: [.product(name: "SharedCore", package: "SharedCore")]),
        .target(name: "LocalizedDateFormatting", dependencies: [.product(name: "SharedCore", package: "SharedCore")]),
        .target(name: "RepliesPeerIds", dependencies: [.product(name: "SharedCore", package: "SharedCore")]),
        .target(
            name: "TelegramUtils",
            dependencies: common + [
                "LocalizedDateFormatting",
                "RepliesPeerIds",
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
            ],
            path: "Sources/TelegramUtils"),
        .target(
            name: "TelegramUtilsShare",
            dependencies: common + [
                "LocalizedDateFormatting",
                "RepliesPeerIds",
                .product(name: "TelegramThemeShare", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContextShare", package: "TelegramContext", condition: nil),
            ],
            path: "Sources/TelegramUtilsShare",
            swiftSettings: [.define("SHARE")]),
        .testTarget(
            name: "TelegramUtilsTests",
            dependencies: ["TelegramUtils"],
            path: "Tests/TelegramUtilsTests"),
    ]
)
