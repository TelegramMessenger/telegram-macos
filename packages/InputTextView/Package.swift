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
        .package(name: "InlineStickers", path: "../InlineStickers"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "LocalAnimations", path: "../LocalAnimations"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "TGModernGrowingTextView", path: "../TGModernGrowingTextView"),
        .package(name: "Loom", path: "../Loom"),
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
                .product(name: "InlineStickers", package: "InlineStickers"),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "LocalAnimations", package: "LocalAnimations", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "TGModernGrowingTextView", package: "TGModernGrowingTextView"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/InputTextView"),
        .testTarget(
            name: "InputTextViewTests",
            dependencies: [
                "InputTextView",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "TGModernGrowingTextView", package: "TGModernGrowingTextView"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ]),
    ]
)
