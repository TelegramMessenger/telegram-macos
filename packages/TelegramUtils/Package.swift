// swift-tools-version:5.5

import Foundation
import PackageDescription

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let common: [Target.Dependency] = [
    .product(name: "SharedCore", package: "SharedCore"),
]

let portableProducts: [Product] = [
    .library(name: "PeerPresenceRefresh", targets: ["PeerPresenceRefresh"]),
    .library(name: "LocalizedDateFormatting", targets: ["LocalizedDateFormatting"]),
    .library(name: "RepliesPeerIds", targets: ["RepliesPeerIds"]),
]
let portable: [Target] = [
    .target(name: "PeerPresenceRefresh", dependencies: common),
    .target(name: "LocalizedDateFormatting", dependencies: common),
    .target(name: "RepliesPeerIds", dependencies: common),
]

let package = portableOnly ? Package(
    name: "TelegramUtils",
    products: portableProducts,
    dependencies: [.package(name: "SharedCore", path: "../SharedCore")],
    targets: portable
) : Package(
    name: "TelegramUtils",
    platforms: [.macOS(.v10_13)],
    products: portableProducts + [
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
    targets: portable + [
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
