// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "StickerPreview",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "StickerPreview", targets: ["StickerPreview"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
    ],
    targets: [
        .target(
            name: "StickerPreview",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
            ],
            path: "Sources/StickerPreview"),
    ]
)
