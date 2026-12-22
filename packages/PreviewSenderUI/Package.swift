// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("LoomTelegramAPI", "../LoomTelegramAPI"),
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramMedia", "../TelegramMedia"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("InputTextView", "../InputTextView"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
]

let package = Package(
    name: "PreviewSenderUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PreviewSenderUI", targets: ["PreviewSenderUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"), .package(name: "InputView", path: "../InputView"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "PreviewSenderUI",
            dependencies: [
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PreviewSenderUI",
            exclude: ["Loom"],
            sources: [
                "CanCollage.swift",
                "MediaGroupPreviewRowItem.swift",
                "MediaPreviewRowItem.swift",
                "PreviewSenderAttachmentEdits.swift",
                "PreviewSenderChildAction.swift",
                "PreviewSenderSession.swift",
                "PreviewSenderLoomScreens.swift",
                "PreviewSenderPendingActions.swift",
                "Strings+PreviewSenderUI.swift",
            ],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "PreviewSenderUITests",
            dependencies: [
                "PreviewSenderUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ]),
    ]
)
