// swift-tools-version:5.9

import Foundation
import PackageDescription

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let deps: [(String, String)] = [
    ("PeerInfoUI", "../PeerInfoUI"),
    ("AvatarEditorUI", "../AvatarEditorUI"),
    ("ApiCredentials", "../ApiCredentials"), ("AppAnalytics", "../AppAnalytics"), ("AuthUI", "../AuthUI"), ("BusinessUI", "../BusinessUI"), ("ChannelSettingsUI", "../ChannelSettingsUI"), ("ChatCompactRows", "../ChatCompactRows"), ("ChatCore", "../ChatCore"), ("ChatDrawnRows", "../ChatDrawnRows"),
    ("ChatExportUI", "../ChatExportUI"), ("ChatHistoryModel", "../ChatHistoryModel"), ("ChatListUI", "../ChatListUI"), ("ChatMessageContent", "../ChatMessageContent"), ("ChatModeTypes", "../ChatModeTypes"), ("ChatUI", "../ChatUI"),
    ("DataUsageUI", "../DataUsageUI"), ("FeatureScreensUI", "../FeatureScreensUI"), ("GalleryUI", "../GalleryUI"), ("HTMLBubbles", "../HTMLBubbles"), ("ImageCanvasUI", "../ImageCanvasUI"), ("InputTextView", "../InputTextView"), ("InstantPageRendering", "../InstantPageRendering"),
    ("InstantPageUI", "../InstantPageUI"), ("InviteLinksUI", "../InviteLinksUI"), ("PreviewSenderUI", "../PreviewSenderUI"), ("StoriesUI", "../StoriesUI"), ("TelegramLinks", "../TelegramLinks"), ("WebAppUI", "../WebAppUI"),
    ("TelegramCallsCore", "../TelegramCallsCore"), ("GroupCallScreenUI", "../GroupCallScreenUI"), ("CallsUI", "../CallsUI"), ("CallVideoLayer", "../CallVideoLayer"), ("PrivateCallScreen", "../PrivateCallScreen"),
    ("LottiePlayer", "../LottiePlayer"), ("LocalAnimations", "../LocalAnimations"),
    ("EntertainmentUI", "../EntertainmentUI"), ("FeatureNavigation", "../FeatureNavigation"), ("HiddenChats", "../HiddenChats"), ("InlineStickerLayer", "../InlineStickerLayer"), ("InputDataUI", "../InputDataUI"), ("PollResultsUI", "../PollResultsUI"),
    ("LoomTelegram", "../LoomTelegram"), ("LoomTelegramAPI", "../LoomTelegramAPI"), ("MediaRecorder", "../MediaRecorder"), ("NewsUI", "../NewsUI"), ("PeerMediaUI", "../PeerMediaUI"), ("PeerModerationUI", "../PeerModerationUI"), ("PlatformServices", "../PlatformServices"),
    ("PremiumUI", "../PremiumUI"), ("QrStudioUI", "../QrStudioUI"), ("SceneEffects", "../SceneEffects"), ("SharedCore", "../SharedCore"), ("StarsUI", "../StarsUI"), ("StatisticsUI", "../StatisticsUI"), ("TelegramContext", "../TelegramContext"), ("TelegramHelpers", "../TelegramHelpers"), ("TelegramMedia", "../TelegramMedia"), ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramTheme", "../TelegramTheme"), ("TelegramUtils", "../TelegramUtils"), ("UniqueGiftBackground", "../UniqueGiftBackground"),
]

let package = Package(
    name: "AppWiring",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "AppWiring", targets: ["AppWiring"])],
    dependencies: [.package(name: "LoomAppKit", path: "../LoomAppKit"), .package(name: "ChatHeaderPanels", path: "../ChatHeaderPanels"), .package(name: "InputView", path: "../InputView"), .package(name: "LockdownMode", path: "../LockdownMode"), .package(name: "Loom", path: "../Loom"), .package(name: "OnDeviceSpeech", path: "../OnDeviceSpeech"), .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend")] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(name: "AppWiring", dependencies: [
            .product(name: "WindowChrome", package: "LoomAppKit"),
            .product(name: "CaptureExclusion", package: "ChatHeaderPanels"), .product(name: "ChatInputText", package: "InputView"), .product(name: "HiddenSpace", package: "HiddenChats"), .product(name: "InlineStickers", package: "InlineStickerLayer"), .product(name: "InputView", package: "InputView"),
            .product(name: "LockdownDialogs", package: "LockdownMode"), .product(name: "LockdownMode", package: "LockdownMode"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
            .product(name: "PeerMediaPaging", package: "PeerMediaUI"),
            .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"), .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"), .product(name: "OnDeviceSpeech", package: "OnDeviceSpeech"), .product(name: "TranslationLanguages", package: "OnDeviceSpeech"),
        ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) }),
    ] + (portableOnly ? [
        .testTarget(name: "AppWiringTests", dependencies: [
            "AppWiring",
            .product(name: "InlineStickers", package: "InlineStickerLayer"), .product(name: "LockdownDialogs", package: "LockdownMode"), .product(name: "LockdownMode", package: "LockdownMode"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomNavigation", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"), .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
        ] + ["ChatModeTypes", "FeatureNavigation", "FeatureScreensUI", "GroupCallScreenUI", "HiddenChats", "InlineStickerLayer", "InputDataUI", "LocalAnimations", "LoomTelegram", "LottiePlayer", "PeerMediaUI", "PlatformServices", "PollResultsUI", "SceneEffects", "SharedCore", "TelegramContext", "TelegramHelpers", "TelegramTheme", "TelegramUtils"].map { .product(name: $0, package: $0) }),
    ] : [])
)
