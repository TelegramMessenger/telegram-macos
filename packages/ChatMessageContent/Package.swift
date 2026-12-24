// swift-tools-version:5.9
import PackageDescription
#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let withEngine = !portableOnly || !engine.isEmpty
let modules = portableOnly ? ["FoundationUtils", "PlatformServices", "Strings"] : ["PlatformServices"]
let engineProducts: [Target.Dependency] = portableOnly
    ? ["Postbox", "SwiftSignalKit", "TelegramCore"].map { .product(name: $0, package: "TelegramEngine") }
    : [.product(name: "SharedCore", package: "SharedCore")]
let package = Package(
    name: "ChatMessageContent",
    platforms: [.macOS(.v10_13)],
    products: portableOnly ? [] : [.library(name: "ChatMessageContent", targets: ["ChatMessageContent"])],
    dependencies: portableOnly ? (engine.isEmpty ? [] : [.package(name: "TelegramEngine", path: engine)] + modules.map { .package(name: $0, path: "../" + $0) }) : [
        .package(name: "ChatCore", path: "../ChatCore"), .package(name: "ChatHistoryModel", path: "../ChatHistoryModel"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"), .package(name: "FeatureNavigation", path: "../FeatureNavigation"),
        .package(name: "HTMLBubbles", path: "../HTMLBubbles"), .package(name: "HostedRows", path: "../HostedRows"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"), .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "InputTextView", path: "../InputTextView"), .package(name: "InstantPageRendering", path: "../InstantPageRendering"),
        .package(name: "Loom", path: "../Loom"), .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "SceneEffects", path: "../SceneEffects"), .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"), .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"), .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputView", path: "../InputView"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ],
    targets: [
        .target(name: "ChatWalletTransferMotion"), .testTarget(name: "ChatWalletTransferMotionTests", dependencies: ["ChatWalletTransferMotion"]),
        .target(name: "EmojiAnimations", dependencies: withEngine ? engineProducts + modules.map { .product(name: $0, package: $0) } : [],
                exclude: withEngine ? [] : ["DiceCache.swift", "EmojiPayloadData.swift", "StickerPackReader.swift"]),
        .testTarget(name: "EmojiAnimationsTests", dependencies: ["EmojiAnimations"] + (withEngine ? engineProducts : []),
                    exclude: withEngine ? [] : ["EmojiConfigurationTests.swift", "StickerPackReaderTests.swift"]),
    ] + (portableOnly ? [] : [
        .target(
            name: "ChatMessageContent",
            dependencies: [
                "ChatWalletTransferMotion", "EmojiAnimations", .product(name: "ChatCore", package: "ChatCore"),
                .product(name: "ChatHistoryModel", package: "ChatHistoryModel"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                .product(name: "HTMLBubbles", package: "HTMLBubbles"),
                .product(name: "HostedRows", package: "HostedRows"),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "InputTextView", package: "InputTextView"),
                .product(name: "InstantPageRendering", package: "InstantPageRendering"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "SceneEffects", package: "SceneEffects"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramMedia", package: "TelegramMedia"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"), .product(name: "InputView", package: "InputView"),
            ],
            path: "Sources/ChatMessageContent",
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]
        ),
        .testTarget(name: "ChatMessageContentTests", dependencies: [
            "ChatMessageContent",
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "InstantPageRendering", package: "InstantPageRendering"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "LoomAppKit", package: "LoomAppKit"),
        ]),
    ])
)
