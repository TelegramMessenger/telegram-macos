// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("GeneralRows", "../GeneralRows"),
    ("InputDataUI", "../InputDataUI"),
    ("AlertsUI", "../AlertsUI"),
    ("LocalAnimations", "../LocalAnimations"),
    ("Translate", "../Translate"),
    ("InstantPageUI", "../InstantPageUI"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatUI", "../ChatUI"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
]

let package = Package(
    name: "TranslateUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TranslateUI", targets: ["TranslateUI"]),
    ],
    dependencies: [
        .package(name: "RichTextEditor", path: "../../submodules/telegram-ios/submodules/TelegramUI/Components/RichTextEditor"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "TranslateUI",
            dependencies: [
                .product(name: "RichTextEditorCore", package: "RichTextEditor", condition: nil),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/TranslateUI"),
    ]
)
