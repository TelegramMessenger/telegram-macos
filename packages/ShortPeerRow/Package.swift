// swift-tools-version:5.5

import PackageDescription

let common: [Target.Dependency] = [
    .product(name: "SharedCore", package: "SharedCore"),
]

let package = Package(
    name: "ShortPeerRow",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ShortPeerRow", targets: ["ShortPeerRow"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
        .package(name: "Loom", path: "../Loom"),
    ],
    targets: [
        .target(
            name: "ShortPeerRow",
            dependencies: common + [.product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                                    .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                                    .product(name: "LoomUI", package: "Loom")],
            path: "Sources/ShortPeerRow"),
        .testTarget(
            name: "ShortPeerRowTests",
            dependencies: [
                "ShortPeerRow",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/ShortPeerRowTests"),
    ]
)
