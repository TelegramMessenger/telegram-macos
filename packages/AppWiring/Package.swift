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
    ("ApiCredentials", "../ApiCredentials"), ("AppAnalytics", "../AppAnalytics"), ("AuthUI", "../AuthUI"), ("BusinessUI", "../BusinessUI"), ("ChannelSettingsUI", "../ChannelSettingsUI"), ("ChatCore", "../ChatCore"),
    ("ChatExportUI", "../ChatExportUI"), ("ChatHistoryModel", "../ChatHistoryModel"), ("ChatInputPanel", "../ChatInputPanel"), ("ChatListUI", "../ChatListUI"), ("ChatMessageContent", "../ChatMessageContent"), ("ChatModeTypes", "../ChatModeTypes"), ("ChatUI", "../ChatUI"),
    ("DataUsageUI", "../DataUsageUI"), ("FeatureScreensUI", "../FeatureScreensUI"), ("GalleryUI", "../GalleryUI"), ("HostedRows", "../HostedRows"), ("HTMLBubbles", "../HTMLBubbles"), ("ImageCanvasUI", "../ImageCanvasUI"), ("InputTextView", "../InputTextView"), ("InstantPageRendering", "../InstantPageRendering"),
    ("InstantPageUI", "../InstantPageUI"), ("InviteLinksUI", "../InviteLinksUI"), ("PreviewSenderUI", "../PreviewSenderUI"), ("StoriesUI", "../StoriesUI"), ("TelegramLinks", "../TelegramLinks"), ("WebAppUI", "../WebAppUI"),
    ("TelegramCallsCore", "../TelegramCallsCore"), ("GroupCallScreenUI", "../GroupCallScreenUI"), ("CallsUI", "../CallsUI"), ("CallVideoLayer", "../CallVideoLayer"), ("PrivateCallScreen", "../PrivateCallScreen"),
    ("LottiePlayer", "../LottiePlayer"), ("LocalAnimations", "../LocalAnimations"),
    ("EntertainmentUI", "../EntertainmentUI"), ("FeatureNavigation", "../FeatureNavigation"), ("HiddenChats", "../HiddenChats"), ("InlineStickerLayer", "../InlineStickerLayer"), ("InputDataUI", "../InputDataUI"), ("PollResultsUI", "../PollResultsUI"),
    ("LoomPlugins", "../LoomPlugins"), ("LoomStore", "../LoomStore"), ("LoomTelegram", "../LoomTelegram"), ("LoomTelegramAPI", "../LoomTelegramAPI"), ("MediaRecorder", "../MediaRecorder"), ("NewsUI", "../NewsUI"), ("PeerMediaUI", "../PeerMediaUI"), ("PeerModerationUI", "../PeerModerationUI"), ("PlatformServices", "../PlatformServices"),
    ("PremiumUI", "../PremiumUI"), ("QrStudioUI", "../QrStudioUI"), ("SceneEffects", "../SceneEffects"), ("SettingsUI", "../SettingsUI"), ("SharedCore", "../SharedCore"), ("StarsUI", "../StarsUI"), ("StatisticsUI", "../StatisticsUI"), ("TelegramContext", "../TelegramContext"), ("TelegramHelpers", "../TelegramHelpers"), ("TelegramMedia", "../TelegramMedia"), ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramTheme", "../TelegramTheme"), ("TelegramUtils", "../TelegramUtils"), ("UniqueGiftBackground", "../UniqueGiftBackground"),
]

let testDependencies: [Target.Dependency] = ["AppAnalytics", "AvatarEditorUI", "CallsUI", "ChatCore", "ChatExportUI", "ChatHistoryModel", "ChatListUI", "ChatModeTypes", "ChatUI", "DataUsageUI", "EntertainmentUI", "FeatureNavigation", "FeatureScreensUI", "GroupCallScreenUI", "HiddenChats", "ImageCanvasUI", "InlineStickerLayer", "InputDataUI", "InputTextView", "InstantPageRendering", "InstantPageUI", "InviteLinksUI", "LocalAnimations", "LoomTelegram", "LoomTelegramAPI", "LottiePlayer", "MediaRecorder", "OnDeviceSpeech", "PeerInfoUI", "PeerMediaUI", "PlatformServices", "PollResultsUI", "PreviewSenderUI", "QrStudioUI", "SceneEffects", "SettingsUI", "SharedCore", "StarsUI", "StoriesUI", "TelegramCallsCore", "TelegramContext", "TelegramHelpers", "TelegramMedia", "TelegramTheme", "TelegramUtils", "WebAppUI"].map { .product(name: $0, package: $0) }

let package = Package(
    name: "AppWiring",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "AppWiring", targets: ["AppWiring"])],
    dependencies: (portableOnly ? [.package(name: "BoundedInflate", path: "../BoundedInflate")] : []) + [.package(name: "LoomAppKit", path: "../LoomAppKit"), .package(name: "LoomApps", path: "../LoomApps"), .package(name: "ChatHeaderPanels", path: "../ChatHeaderPanels"), .package(name: "InputView", path: "../InputView"), .package(name: "LockdownMode", path: "../LockdownMode"), .package(name: "Loom", path: "../Loom"), .package(name: "OnDeviceSpeech", path: "../OnDeviceSpeech"), .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"), .package(name: "TelegramXPC", path: "../TelegramXPC")] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(name: "AppWiring", dependencies: [
            .product(name: "WindowChrome", package: "LoomAppKit"),
            .product(name: "CaptureExclusion", package: "ChatHeaderPanels"), .product(name: "ChatInputText", package: "InputView"), .product(name: "InlineStickers", package: "InlineStickerLayer"), .product(name: "InputView", package: "InputView"),
            .product(name: "LockdownDialogs", package: "LockdownMode"), .product(name: "LockdownMode", package: "LockdownMode"), .product(name: "Loom3D", package: "Loom"), .product(name: "LoomAppsBridge", package: "LoomApps"), .product(name: "LoomAppsCore", package: "LoomApps"), .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomTools", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomUpdates", package: "LoomStore"), .product(name: "ModelPreviewCore", package: "TelegramXPC"), .product(name: "GalleryModels", package: "GalleryUI"),
            .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"), .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"), .product(name: "OnDeviceSpeech", package: "OnDeviceSpeech"), .product(name: "TranslationLanguages", package: "OnDeviceSpeech"),
        ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) }),
    ] + (portableOnly ? [
        .testTarget(name: "AppWiringTests", dependencies: [
            "AppWiring", .product(name: "AccountTestSupport", package: "TelegramContext"),
            .product(name: "ChatInputText", package: "InputView"), .product(name: "ContentDigest", package: "BoundedInflate"), .product(name: "LoomUpdates", package: "LoomStore"), .product(name: "InlineStickers", package: "InlineStickerLayer"), .product(name: "LockdownDialogs", package: "LockdownMode"), .product(name: "LockdownMode", package: "LockdownMode"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomNavigation", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformTestSupport", package: "PlatformServices"), .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"), .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"), .product(name: "ThemeTestSupport", package: "TelegramTheme"),
        ] + testDependencies),
    ] : [])
)
