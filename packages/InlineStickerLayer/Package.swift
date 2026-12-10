// swift-tools-version:5.5

import PackageDescription
import Foundation

let benchSettings: [SwiftSetting] = ProcessInfo.processInfo.environment["LOOM_BENCH"] == "1" ? [.define("LOOM_BENCH")] : []

let deps: [(String, String)] = [
    ("TelegramUtils", "../TelegramUtils"),
    ("LottiePlayer", "../LottiePlayer"),
    ("SharedCore", "../SharedCore"),
    ("LoomNativeShimmer", "../LoomNativeShimmer"),
    ("InlineStickers", "../InlineStickers"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("LokiRng", "../../submodules/telegram-ios/submodules/Utils/LokiRng"),
]

let package = Package(
    name: "InlineStickerLayer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InlineStickerLayer", targets: ["InlineStickerLayer"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "InlineStickerLayer",
            dependencies: [
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/InlineStickerLayer",
            swiftSettings: benchSettings),
    ]
)
