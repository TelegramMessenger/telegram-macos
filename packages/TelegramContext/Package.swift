// swift-tools-version:5.5

import PackageDescription

let common: [Target.Dependency] = [
    .product(name: "SharedCore", package: "SharedCore"),
]

let package = Package(
    name: "TelegramContext",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramContext", targets: ["TelegramContext"]),
        .library(name: "TelegramContextShare", targets: ["TelegramContextShare"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "InlineStickers", path: "../InlineStickers"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "FetchManager", path: "../FetchManager"),
        .package(name: "Reactions", path: "../Reactions"),
        .package(name: "DiceCache", path: "../DiceCache"),
        .package(name: "CaptureExclusion", path: "../CaptureExclusion"),
    ],
    targets: [
        .target(
            name: "TelegramContext",
            dependencies: common + [
                .product(name: "FetchManager", package: "FetchManager", condition: nil),
                .product(name: "Reactions", package: "Reactions", condition: nil),
                .product(name: "DiceCache", package: "DiceCache", condition: nil),
                .product(name: "CaptureExclusion", package: "CaptureExclusion", condition: nil),
                .product(name: "InlineStickers", package: "InlineStickers", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
            ],
            path: "Sources/TelegramContext"),
        .target(
            name: "TelegramContextShare",
            dependencies: common,
            path: "Sources/TelegramContextShare",
            swiftSettings: [.define("SHARE")]),
    ]
)
