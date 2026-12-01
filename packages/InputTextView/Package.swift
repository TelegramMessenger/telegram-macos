// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "InputTextView",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InputTextView", targets: ["InputTextView"]),
    ],
    dependencies: [
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "RichTextEditor", path: "../../submodules/telegram-ios/submodules/TelegramUI/Components/RichTextEditor"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "Translate", path: "../Translate"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "LocalAnimations", path: "../LocalAnimations"),
    ],
    targets: [
        .target(
            name: "InputTextView",
            dependencies: [
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
                .product(name: "RichTextEditorCore", package: "RichTextEditor"),
                .product(name: "TelegramMedia", package: "TelegramMedia", condition: nil),
                .product(name: "Translate", package: "Translate", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "LocalAnimations", package: "LocalAnimations", condition: nil),
            ],
            path: "Sources/InputTextView"),
    ]
)
