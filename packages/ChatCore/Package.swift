// swift-tools-version:5.9

import PackageDescription

let albumTargets: [Target] = [
    .target(name: "AlbumGeometry"),
    .testTarget(name: "AlbumGeometryTests", dependencies: ["AlbumGeometry"]),
    .target(name: "DraftSaves"),
    .testTarget(name: "DraftSavesTests", dependencies: ["DraftSaves"]),
]

let messageRules: [Target.Dependency] = [
    "SharedCore", "TelegramContext", "TelegramLinks",
    .product(name: "LoomCore", package: "Loom"), .product(name: "TextDetection", package: "LoomTelegramAPI"),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if !portableOnly {
package = Package(
    name: "ChatCore", platforms: [.macOS(.v10_13)],
    products: [.library(name: "ChatCore", targets: ["ChatCore"])],
    dependencies: [
        .package(path: "../Loom"),
        .package(name: "RichTextEditor", path: "../../submodules/telegram-ios/submodules/TelegramUI/Components/RichTextEditor"),
        .package(path: "../SharedCore"),
        .package(path: "../AppAnalytics"), .package(path: "../TelegramMedia"), .package(path: "../OnDeviceSpeech"), .package(path: "../ChatHistoryModel"),
        .package(path: "../ChatHistoryPosition"), .package(path: "../ChatModeTypes"), .package(path: "../FeatureNavigation"),
        .package(path: "../HiddenChats"), .package(path: "../HostedRows"),
        .package(path: "../InlineStickerLayer"), .package(path: "../InputDataUI"), .package(path: "../InputTextView"),
        .package(path: "../InstantPageRendering"), .package(path: "../LocalAnimations"),
        .package(path: "../TelegramHelpers"), .package(path: "../TelegramContext"),
        .package(path: "../LoomTelegramAPI"), .package(path: "../TelegramLinks"), .package(path: "../TelegramTheme"), .package(path: "../TelegramUtils"),
        .package(path: "../UniqueGiftBackground"),
        .package(name: "InputView", path: "../InputView"), .package(path: "../PlatformServices"), .package(path: "../TelegramCoreBackend"),
    ],
    targets: albumTargets + [
        .target(name: "HistoryPointer", dependencies: ["PlatformServices"]), .testTarget(name: "HistoryPointerTests", dependencies: ["HistoryPointer", "PlatformServices"]),
        .target(name: "ChatMessageRules", dependencies: messageRules), .testTarget(name: "ChatMessageRulesTests", dependencies: ["ChatMessageRules", "SharedCore", .product(name: "LoomCore", package: "Loom")]),
        .target(name: "ChatCore", dependencies: [
            "AlbumGeometry", "ChatMessageRules",
            "HistoryPointer", "SharedCore", "AppAnalytics", "TelegramMedia", "OnDeviceSpeech", "ChatHistoryModel", "ChatHistoryPosition", "ChatModeTypes",
            "FeatureNavigation", "HiddenChats", "HostedRows", "InlineStickerLayer", "InputDataUI", "InputTextView",
            "InstantPageRendering", "LocalAnimations", "TelegramHelpers", "TelegramContext",
            "TelegramLinks", "TelegramTheme", "TelegramUtils", "UniqueGiftBackground",
            "DraftSaves",
            .product(name: "ChatHistoryChanges", package: "ChatHistoryPosition"),
            .product(name: "ChatPermissions", package: "ChatModeTypes"), .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"), .product(name: "TextDetection", package: "LoomTelegramAPI"), .product(name: "RichTextEditorCore", package: "RichTextEditor"),
            .product(name: "ChatInputText", package: "InputView"), .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
        ]),
        .testTarget(name: "ChatCoreTests", dependencies: ["ChatCore", "SharedCore", "ChatModeTypes", .product(name: "InputView", package: "InputView")]),
    ]
)
} else {
let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false
package = Package(name: "ChatCore", products: [.library(name: "AlbumGeometry", targets: ["AlbumGeometry"])],
                      dependencies: [.package(path: "../PlatformServices")] + (hasEngine ? [
    .package(path: "../Loom"), .package(path: "../LoomTelegramAPI"), .package(path: "../SharedCore"), .package(path: "../TelegramContext"), .package(path: "../TelegramLinks"),
] : []), targets: albumTargets + [
    .target(name: "HistoryPointer", dependencies: ["PlatformServices"]), .testTarget(name: "HistoryPointerTests", dependencies: ["HistoryPointer", "PlatformServices"]),
] + (hasEngine ? [
    .target(name: "ChatMessageRules", dependencies: messageRules), .testTarget(name: "ChatMessageRulesTests", dependencies: ["ChatMessageRules", "SharedCore", .product(name: "LoomCore", package: "Loom")]),
] : []))
}
