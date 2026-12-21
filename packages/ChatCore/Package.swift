// swift-tools-version:5.9

import PackageDescription
import Foundation

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("AppAnalytics", "../AppAnalytics"),
    ("TelegramMedia", "../TelegramMedia"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatHistoryPosition", "../ChatHistoryPosition"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("HTMLBubbles", "../HTMLBubbles"),
    ("HiddenChats", "../HiddenChats"),
    ("HostedRows", "../HostedRows"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("InputDataUI", "../InputDataUI"),
    ("InputTextView", "../InputTextView"),
    ("InstantPageRendering", "../InstantPageRendering"),
    ("LocalAnimations", "../LocalAnimations"),
    ("MediaRecorder", "../MediaRecorder"),
    ("TelegramHelpers", "../TelegramHelpers"),
    ("TelegramCallsCore", "../TelegramCallsCore"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramLinks", "../TelegramLinks"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramUtils", "../TelegramUtils"),
    ("UniqueGiftBackground", "../UniqueGiftBackground"),
]

let package = Package(
    name: "ChatCore",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatCore", targets: ["ChatCore"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "RichTextEditor", path: "../../submodules/telegram-ios/submodules/TelegramUI/Components/RichTextEditor"),
        .package(name: "WidgetSandbox", path: "../../third-party/widget-sandbox"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "ChatCore",
            dependencies: [
                .product(name: "ChatHistoryChanges", package: "ChatHistoryPosition"),
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "RichTextEditorCore", package: "RichTextEditor"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
            ] + deps.map { .product(name: $0.0, package: $0.0) },
            path: "Sources/ChatCore"
        ),
        .testTarget(name: "ChatCoreTests", dependencies: [
            "ChatCore",
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "ChatModeTypes", package: "ChatModeTypes"),
        ]),
    ]
)
