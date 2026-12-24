// swift-tools-version:5.9

import Foundation
import PackageDescription

let deps: [(String, String)] = [
    ("LoomTelegramAPI", "../LoomTelegramAPI"),
    ("SharedCore", "../SharedCore"),
    ("AppAnalytics", "../AppAnalytics"),
    ("TelegramMedia", "../TelegramMedia"),
    ("ChatCore", "../ChatCore"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("DocumentXPC", "../DocumentXPC"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("HTMLBubbles", "../HTMLBubbles"),
    ("HiddenChats", "../HiddenChats"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("InputDataUI", "../InputDataUI"),
    ("InputTextView", "../InputTextView"),
    ("InstantPageRendering", "../InstantPageRendering"),
    ("LocalAnimations", "../LocalAnimations"),
    ("LockdownMode", "../LockdownMode"),
    ("MediaDecodeXPC", "../MediaDecodeXPC"),
    ("MediaRecorder", "../MediaRecorder"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("OpusBinding", "../../submodules/telegram-ios/submodules/OpusBinding"),
    ("RichTextEditorViews", "../RichTextEditorViews"),
    ("TelegramCallsCore", "../TelegramCallsCore"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramUtils", "../TelegramUtils"),
]

let package = Package(
    name: "ChatInputPanel",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatInputPanel", targets: ["ChatInputPanel"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "RichTextEditor", path: "../../submodules/telegram-ios/submodules/TelegramUI/Components/RichTextEditor"),
        .package(name: "InputView", path: "../InputView"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "ChatInputPanel",
            dependencies: [
                .product(name: "LockdownDialogs", package: "LockdownMode"),
                .product(name: "AppTooltips", package: "MediaRecorder"),
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "RichTextEditorCore", package: "RichTextEditor"), .product(name: "InputView", package: "InputView"),
            ] + deps.map { .product(name: $0.0, package: $0.0) },
            path: "Sources/ChatInputPanel"
        ),
        .testTarget(
            name: "ChatInputPanelTests",
            dependencies: [
                "ChatInputPanel",
                .product(name: "SharedCore", package: "SharedCore"),
            ]
        ),
    ]
)

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

if portableOnly {
package.products = []
package.dependencies = [.package(name: "PlatformServices", path: "../PlatformServices")]
for target in package.targets { target.dependencies = [.product(name: "PlatformServices", package: "PlatformServices")] }
package.targets[0].sources = ["ChatDictationPCM.swift", "ChatInputDictationEngine.swift", "ChatInputDictationText.swift"]
package.targets[1].dependencies.append("ChatInputPanel")
}
