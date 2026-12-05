// swift-tools-version:5.9

import Foundation
import PackageDescription

let benchSettings: [SwiftSetting] = ProcessInfo.processInfo.environment["LOOM_BENCH"] == "1" ? [.define("LOOM_BENCH")] : []

let package = Package(
    name: "SidebarUI",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "SidebarUI", targets: ["SidebarUI"])],
    dependencies: [
        .package(name: "AlertsUI", path: "../AlertsUI"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "InlineStickers", path: "../InlineStickers"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "HiddenChats", path: "../HiddenChats"),
        .package(name: "LocalAnimations", path: "../LocalAnimations"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "ShortPeerRow", path: "../ShortPeerRow"),
        .package(name: "InputTextView", path: "../InputTextView"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ],
    targets: [
        .target(name: "SidebarUI", dependencies: [
            .product(name: "AlertsUI", package: "AlertsUI"),
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "InlineStickers", package: "InlineStickers"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "HiddenChats", package: "HiddenChats"),
            .product(name: "LocalAnimations", package: "LocalAnimations"),
            .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
            .product(name: "ShortPeerRow", package: "ShortPeerRow"),
            .product(name: "InputTextView", package: "InputTextView"),
            .product(name: "InlineStickerLayer", package: "InlineStickerLayer"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
        ], exclude: ["Loom"], swiftSettings: benchSettings, plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "SidebarUITests", dependencies: ["SidebarUI", .product(name: "LoomCore", package: "Loom"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomUI", package: "Loom")])
    ]
)
