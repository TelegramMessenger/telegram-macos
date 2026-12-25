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
    ("RichTextEditorViews", "../RichTextEditorViews"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramUtils", "../TelegramUtils"),
]

let chatDictation: Target = .target(
    name: "ChatDictation",
    dependencies: [
        .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "SharedCore", package: "SharedCore"),
    ])
let chatDictationTests: Target = .testTarget(
    name: "ChatDictationTests",
    dependencies: [
        "ChatDictation",
        .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "SharedCore", package: "SharedCore"),
    ])

let panelTests: Target = .testTarget(name: "ChatInputPanelTests", dependencies: [
    "ChatDictation", "ChatInputPanel", .product(name: "InputView", package: "InputView"), .product(name: "SharedCore", package: "SharedCore"),
    .product(name: "RichTextEditorCore", package: "RichTextEditor"), .product(name: "RichTextEditorViews", package: "RichTextEditorViews"),
])

let package = Package(
    name: "ChatInputPanel",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatDictation", targets: ["ChatDictation"]),
        .library(name: "ChatInputPanel", targets: ["ChatInputPanel"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "RichTextEditor", path: "../../submodules/telegram-ios/submodules/TelegramUI/Components/RichTextEditor"),
        .package(name: "InputView", path: "../InputView"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        chatDictation,
        chatDictationTests,
        .target(
            name: "ChatInputPanel",
            dependencies: [
                "ChatDictation",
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
        panelTests,
    ]
)

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

if portableOnly {
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
package.platforms = nil
package.products = []
package.dependencies = [.package(name: "PlatformServices", path: "../PlatformServices")]
package.targets = [chatDictation, chatDictationTests]
if engine.isEmpty {
    for target in package.targets { target.dependencies.removeLast() }
    chatDictation.exclude = ["ChatDictationFeedback.swift", "ChatRecordedAudioNativeTranscription.swift"]
    chatDictationTests.exclude = ["ChatRecordedAudioNativeTranscriptionTests.swift"]
} else {
    package.products = [.library(name: "ChatDictation", targets: ["ChatDictation"])]
    package.dependencies.append(.package(name: "SharedCore", path: "../SharedCore"))
}
}
