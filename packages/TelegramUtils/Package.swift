// swift-tools-version:5.5

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let common: [Target.Dependency] = [
    .product(name: "SharedCore", package: "SharedCore"),
]

let package = Package(
    name: "TelegramUtils",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PeerPresenceRefresh", targets: ["PeerPresenceRefresh"]),
        .library(name: "LocalizedDateFormatting", targets: ["LocalizedDateFormatting"]),
        .library(name: "PeerDisplayName", targets: ["PeerDisplayName"]),
        .library(name: "RepliesPeerIds", targets: ["RepliesPeerIds"]),
        .library(name: "TelegramUtils", targets: ["TelegramUtils"]),
        .library(name: "TelegramUtilsShare", targets: ["TelegramUtilsShare"]),
        .library(name: "UITestSupport", targets: ["UITestSupport"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
    ],
    targets: [
        .target(name: "PeerPresenceRefresh", dependencies: [.product(name: "SharedCore", package: "SharedCore")]),
        .target(name: "LocalizedDateFormatting", dependencies: [.product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SharedCore", package: "SharedCore")]),
        .target(name: "PeerDisplayName", dependencies: [.product(name: "SharedCore", package: "SharedCore")]),
        .target(name: "RepliesPeerIds", dependencies: [.product(name: "SharedCore", package: "SharedCore")]),
        .target(
            name: "TelegramUtils",
            dependencies: common + [
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                "LocalizedDateFormatting",
                "PeerDisplayName",
                "RepliesPeerIds",
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
            ],
            path: "Sources/TelegramUtils"),
        .target(
            name: "TelegramUtilsShare",
            dependencies: common + [
                "PeerDisplayName",
                "RepliesPeerIds",
                .product(name: "TelegramThemeShare", package: "TelegramTheme", condition: nil), .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/TelegramUtilsShare",
            swiftSettings: [.define("SHARE")]),
        .target(
            name: "UITestSupport",
            dependencies: common + [
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "TelegramContext", package: "TelegramContext"), .product(name: "TelegramTheme", package: "TelegramTheme"),
            ] + (portableOnly ? [] : [.product(name: "PlatformMac", package: "PlatformMac")]),
            path: "Tests/UITestSupport"),
        .testTarget(
            name: "TelegramUtilsTests",
            dependencies: ["TelegramUtils", .product(name: "AccountTestSupport", package: "TelegramContext"), "LocalizedDateFormatting", "PeerDisplayName", "PeerPresenceRefresh", .product(name: "SharedCore", package: "SharedCore"),
                           .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "TelegramTheme", package: "TelegramTheme")],
            path: "Tests/TelegramUtilsTests"),
    ]
)

let hasEngine = ProcessInfo.processInfo.environment["TELEGRAM_ENGINE"]?.isEmpty == false
if portableOnly {
    let portable = ["PeerPresenceRefresh", "LocalizedDateFormatting", "PeerDisplayName", "RepliesPeerIds"] + (hasEngine ? ["TelegramUtils", "UITestSupport"] : [])
    package.products = portable.map { .library(name: $0, targets: [$0]) }
    package.targets.removeAll { !portable.contains($0.name) && !(hasEngine && $0.name == "TelegramUtilsTests") }
    package.dependencies = [.package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "SharedCore", path: "../SharedCore")] + (hasEngine ? [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
    ] : [])
    if hasEngine { package.targets.filter { ["TelegramUtils", "UITestSupport"].contains($0.name) }.forEach { $0.dependencies.append(.product(name: "LoomSignalBridge", package: "SharedCore")) } }
}
