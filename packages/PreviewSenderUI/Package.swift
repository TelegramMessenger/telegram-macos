// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("HostedRows", "../HostedRows"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("DiceCache", "../DiceCache"),
    ("InlineStickers", "../InlineStickers"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("MessageUtils", "../MessageUtils"),
    ("InputDataUI", "../InputDataUI"),
    ("AlertsUI", "../AlertsUI"),
    ("LocalAnimations", "../LocalAnimations"),
    ("FilePanels", "../FilePanels"),
    ("ArchiveUtils", "../ArchiveUtils"),
    ("ImageCanvasUI", "../ImageCanvasUI"),
    ("AvatarEditorUI", "../AvatarEditorUI"),
    ("TGModernGrowingTextView", "../TGModernGrowingTextView"),
    ("InputTextView", "../InputTextView"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatUI", "../ChatUI"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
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
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "PreviewSenderUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PreviewSenderUI",
            exclude: ["Loom"],
            sources: [
                "CanCollage.swift",
                "MediaGroupPreviewRowItem.swift",
                "MediaPaidPriceLoomLibrary.swift",
                "MediaPreviewRowItem.swift",
                "PreviewSenderAttachmentEdits.swift",
                "PreviewSenderChildAction.swift",
                "PreviewSenderController.swift",
                "PreviewSenderLoomLibrary.swift",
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
                .product(name: "TelegramMediaUtils", package: "TelegramMediaUtils"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "rnoise", package: "rnoise"),
            ]),
    ]
)
