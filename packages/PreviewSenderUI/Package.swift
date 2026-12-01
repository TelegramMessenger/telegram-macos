// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("MessageUtils", "../MessageUtils"),
    ("GeneralRows", "../GeneralRows"),
    ("InputDataUI", "../InputDataUI"),
    ("AlertsUI", "../AlertsUI"),
    ("LocalAnimations", "../LocalAnimations"),
    ("FilePanels", "../FilePanels"),
    ("ArchiveUtils", "../ArchiveUtils"),
    ("InlineMediaGrid", "../InlineMediaGrid"),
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
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "PreviewSenderUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PreviewSenderUI",
            sources: [
                "CanCollage.swift",
                "MediaGroupPreviewRowItem.swift",
                "MediaPaidSetterController.swift",
                "MediaPreviewRowItem.swift",
                "PreviewSenderAttachmentEdits.swift",
                "PreviewSenderChildAction.swift",
                "PreviewSenderController.swift",
                "PreviewSenderPendingActions.swift",
                "PreviewSenderUIHooks.swift",
            ]),
    ]
)
