// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("ApiCredentials", "../ApiCredentials"), ("AppAnalytics", "../AppAnalytics"), ("BusinessUI", "../BusinessUI"), ("CallsUI", "../CallsUI"), ("ChatCore", "../ChatCore"), ("ChatExportUI", "../ChatExportUI"), ("ChatHistoryModel", "../ChatHistoryModel"), ("ChatListUI", "../ChatListUI"), ("ChatMessageContent", "../ChatMessageContent"), ("ChatModeTypes", "../ChatModeTypes"), ("DataUsageUI", "../DataUsageUI"),
    ("EntertainmentUI", "../EntertainmentUI"), ("FeatureNavigation", "../FeatureNavigation"), ("GroupCallScreenUI", "../GroupCallScreenUI"), ("HiddenChats", "../HiddenChats"), ("InlineStickerLayer", "../InlineStickerLayer"), ("InputDataUI", "../InputDataUI"), ("InputTextView", "../InputTextView"), ("PollResultsUI", "../PollResultsUI"),
    ("LoomTelegram", "../LoomTelegram"), ("LoomTelegramAPI", "../LoomTelegramAPI"), ("MediaRecorder", "../MediaRecorder"), ("NewsUI", "../NewsUI"), ("PeerMediaUI", "../PeerMediaUI"), ("PeerModerationUI", "../PeerModerationUI"), ("PlatformServices", "../PlatformServices"),
    ("PremiumUI", "../PremiumUI"), ("PreviewSenderUI", "../PreviewSenderUI"), ("QrStudioUI", "../QrStudioUI"), ("SceneEffects", "../SceneEffects"), ("SharedCore", "../SharedCore"), ("StarsUI", "../StarsUI"), ("StatisticsUI", "../StatisticsUI"), ("TelegramCallsCore", "../TelegramCallsCore"), ("TelegramContext", "../TelegramContext"), ("TelegramHelpers", "../TelegramHelpers"), ("TelegramMedia", "../TelegramMedia"), ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramTheme", "../TelegramTheme"), ("TelegramUtils", "../TelegramUtils"), ("UniqueGiftBackground", "../UniqueGiftBackground"),
]

let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let enginePackages: [Package.Dependency] = engine.isEmpty ? [] : [.package(name: "TelegramEngine", path: engine)]
let encryption: [Target.Dependency] = engine.isEmpty ? [] : [.product(name: "EncryptionProvider", package: "TelegramEngine")]

let package = Package(
    name: "AppWiring",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "AppWiring", targets: ["AppWiring"])],
    dependencies: [.package(name: "ChatHeaderPanels", path: "../ChatHeaderPanels"), .package(name: "InputView", path: "../InputView"), .package(name: "LockdownMode", path: "../LockdownMode"), .package(name: "Loom", path: "../Loom"), .package(name: "OnDeviceSpeech", path: "../OnDeviceSpeech"), .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend")] + deps.map { .package(name: $0.0, path: $0.1) } + enginePackages,
    targets: [
        .target(name: "AppWiring", dependencies: [
            .product(name: "CaptureExclusion", package: "ChatHeaderPanels"), .product(name: "ChatInputText", package: "InputView"), .product(name: "InputView", package: "InputView"),
            .product(name: "InlineStickers", package: "InlineStickerLayer"), .product(name: "LockdownDialogs", package: "LockdownMode"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PeerMediaPaging", package: "PeerMediaUI"),
            .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"), .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"), .product(name: "OnDeviceSpeech", package: "OnDeviceSpeech"), .product(name: "TranslationLanguages", package: "OnDeviceSpeech"),
        ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) }),
        .testTarget(name: "AppWiringTests", dependencies: [
            "AppWiring",
            .product(name: "ChatListUI", package: "ChatListUI"),
            .product(name: "FeatureNavigation", package: "FeatureNavigation"),
            .product(name: "GroupCallScreenUI", package: "GroupCallScreenUI"),
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "PollResultsUI", package: "PollResultsUI"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
        ] + encryption),
    ]
)
