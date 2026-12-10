// swift-tools-version:5.5

import PackageDescription

let common: [Target.Dependency] = [
    .product(name: "SharedCore", package: "SharedCore"),
]

let package = Package(
    name: "ShortPeerRow",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatActivityDrawing", targets: ["ChatActivityDrawing"]),
        .library(name: "ShortPeerRow", targets: ["ShortPeerRow"]),
    ],
    dependencies: [
        .package(path: "../ChatActivityGeometry"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomPeerImages", path: "../LoomPeerImages"),
    ],
    targets: [
        .target(
            name: "ChatActivityDrawing",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "ChatActivityGeometry", package: "ChatActivityGeometry"),
            ]),
        .target(
            name: "ShortPeerRow",
            dependencies: common + [
                .product(name: "ChatActivityGeometry", package: "ChatActivityGeometry"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomPeerImages", package: "LoomPeerImages"),
            ],
            path: "Sources/ShortPeerRow"),
        .testTarget(
            name: "ShortPeerRowTests",
            dependencies: [
                "ChatActivityDrawing",
                "ShortPeerRow",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/ShortPeerRowTests"),
    ]
)
