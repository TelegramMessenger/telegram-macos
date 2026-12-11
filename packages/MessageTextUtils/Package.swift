// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "MessageTextUtils",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MessageTextUtils", targets: ["MessageTextUtils"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "MessageMedia", path: "../MessageMedia"),
        .package(name: "MessageUtils", path: "../MessageUtils"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
    ],
    targets: [
        .target(
            name: "MessageTextUtils",
            dependencies: [
                .product(name: "MessageDateFormatting", package: "MessageUtils"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "MessageMedia", package: "MessageMedia", condition: nil),
                .product(name: "MessageUtils", package: "MessageUtils", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
            ],
            path: "Sources/MessageTextUtils"),
        .testTarget(
            name: "MessageTextUtilsTests",
            dependencies: ["MessageTextUtils"],
            path: "Tests/MessageTextUtilsTests"),
    ]
)
