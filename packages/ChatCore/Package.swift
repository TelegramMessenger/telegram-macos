// swift-tools-version:5.9

import PackageDescription

let albumTargets: [Target] = [
    .target(name: "AlbumGeometry", dependencies: ["TelegramRust"]),
    .testTarget(name: "AlbumGeometryTests", dependencies: ["AlbumGeometry"]),
    .target(name: "DraftSaves"),
    .testTarget(name: "DraftSavesTests", dependencies: ["DraftSaves"]),
]

let messageRules: [Target.Dependency] = [
    "SharedCore", "TelegramContext", "TelegramLinks",
    .product(name: "ChatPermissions", package: "ChatModeTypes"), .product(name: "MessageTypes", package: "ChatModeTypes"),
    .product(name: "LoomApp", package: "Loom"), .product(name: "TextDetection", package: "LoomTelegramAPI"), .product(name: "TelegramRust", package: "TelegramRust"),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let editorPackage: Package.Dependency = portableOnly ? .package(name: "TelegramEngine", path: engine)
    : .package(name: "RichTextEditor", path: "../../submodules/telegram-ios/submodules/TelegramUI/Components/RichTextEditor")

let package: Package
if !portableOnly || !engine.isEmpty {
package = Package(
    name: "ChatCore", platforms: [.macOS(.v10_13)],
    products: [.library(name: "ChatCore", targets: ["ChatCore"]), .library(name: "AlbumGeometry", targets: ["AlbumGeometry"])],
    dependencies: [
        .package(path: "../Loom"),
        editorPackage,
        .package(path: "../SharedCore"),
        .package(path: "../AppAnalytics"), .package(path: "../TelegramMedia"), .package(path: "../OnDeviceSpeech"), .package(path: "../ChatHistoryModel"),
        .package(path: "../ChatHistoryPosition"), .package(path: "../ChatModeTypes"), .package(path: "../FeatureNavigation"),
        .package(path: "../HiddenChats"), .package(path: "../HostedRows"),
        .package(path: "../InlineStickerLayer"), .package(path: "../InputDataUI"), .package(path: "../InputTextView"),
        .package(path: "../InstantPageRendering"), .package(path: "../LocalAnimations"), .package(path: "../LockdownMode"),
        .package(path: "../TelegramContext"),
        .package(path: "../LoomTelegramAPI"), .package(path: "../TelegramLinks"), .package(path: "../TelegramTheme"), .package(path: "../TelegramUtils"),
        .package(path: "../UniqueGiftBackground"),
        .package(name: "InputView", path: "../InputView"), .package(path: "../PlatformServices"), .package(path: "../TelegramCoreBackend"), .package(path: "../TelegramRust"),
    ],
    targets: albumTargets + [
        .target(name: "HistoryPointer", dependencies: ["PlatformServices"]), .testTarget(name: "HistoryPointerTests", dependencies: ["HistoryPointer", "PlatformServices"]),
        .target(name: "ChatMessageRules", dependencies: messageRules), .testTarget(name: "ChatMessageRulesTests", dependencies: ["ChatMessageRules", "SharedCore", .product(name: "MessageTypes", package: "ChatModeTypes"), .product(name: "LoomCore", package: "Loom")]),
        .target(name: "ChatCore", dependencies: [
            "AlbumGeometry", "ChatMessageRules",
            "HistoryPointer", "SharedCore", "AppAnalytics", "TelegramMedia", "OnDeviceSpeech", "ChatHistoryModel", "ChatHistoryPosition", "ChatModeTypes",
            "FeatureNavigation", "HiddenChats", "HostedRows", "InlineStickerLayer", "InputDataUI", "InputTextView",
            "InstantPageRendering", "LocalAnimations", "TelegramContext",
            "TelegramLinks", "TelegramTheme", "TelegramUtils", "UniqueGiftBackground",
            "DraftSaves",
            .product(name: "ChatHistoryChanges", package: "ChatHistoryPosition"), .product(name: "LockdownDialogs", package: "LockdownMode"),
            .product(name: "ChatPermissions", package: "ChatModeTypes"), .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"), .product(name: "TextDetection", package: "LoomTelegramAPI"), .product(name: "RichTextEditorCore", package: portableOnly ? "TelegramEngine" : "RichTextEditor"),
            .product(name: "ChatInputText", package: "InputView"), .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"), .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            "TelegramRust",
        ]),
        .testTarget(name: "ChatCoreTests", dependencies: ["ChatCore", "ChatHistoryPosition", "HostedRows", "SharedCore", "ChatModeTypes", "TelegramUtils", .product(name: "InputView", package: "InputView"), .product(name: "LoomCompiler", package: "Loom"), "PlatformServices"]),
    ]
)
} else {
package = Package(name: "ChatCore", products: [.library(name: "AlbumGeometry", targets: ["AlbumGeometry"])], dependencies: [.package(path: "../PlatformServices"), .package(path: "../TelegramRust")], targets: albumTargets + [
    .target(name: "HistoryPointer", dependencies: ["PlatformServices"]), .testTarget(name: "HistoryPointerTests", dependencies: ["HistoryPointer", "PlatformServices"]),
])
}
