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
    ("TelegramRust", "../TelegramRust"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramUtils", "../TelegramUtils"),
]

let chatDictation: Target = .target(
    name: "ChatDictation",
    dependencies: [
        .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "TelegramRust", package: "TelegramRust"),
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
    "ChatDictation", "ChatInputPanel", .product(name: "InputView", package: "InputView"), .product(name: "MediaRecorder", package: "MediaRecorder"), .product(name: "SharedCore", package: "SharedCore"),
    .product(name: "RichTextEditorCore", package: "RichTextEditor"), .product(name: "RichTextEditorViews", package: "RichTextEditorViews"),
    .product(name: "LoomUI", package: "Loom"),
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
        .package(name: "InputView", path: "../InputView"), .package(path: "../TelegramCoreBackend"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        chatDictation,
        chatDictationTests,
        .target(
            name: "ChatInputPanel",
            dependencies: [
                "ChatDictation",
                .product(name: "LockdownDialogs", package: "LockdownMode"),
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "LoomApp", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "RichTextEditorCore", package: "RichTextEditor"), .product(name: "InputView", package: "InputView"), .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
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
if engine.isEmpty {
    package.products = []
    package.dependencies = ["PlatformServices", "TelegramRust"].map { .package(name: $0, path: "../" + $0) }
    package.targets = [chatDictation, chatDictationTests]
    for target in package.targets { target.dependencies.removeLast() }
    chatDictation.exclude = ["ChatDictationFeedback.swift", "ChatRecordedAudioNativeTranscription.swift"]
    chatDictationTests.exclude = ["ChatRecordedAudioNativeTranscriptionTests.swift"]
} else {
    package.dependencies = package.dependencies.filter { $0.name != "RichTextEditor" } + [.package(name: "TelegramEngine", path: engine)]
    for target in package.targets.dropFirst(2) {
        target.dependencies = target.dependencies.filter {
            if case let .productItem(name, _, _, _) = $0 { name != "RichTextEditorCore" } else { true }
        } + [.product(name: "RichTextEditorCore", package: "TelegramEngine"), .product(name: "LoomSignalBridge", package: "SharedCore")]
    }
}
}
