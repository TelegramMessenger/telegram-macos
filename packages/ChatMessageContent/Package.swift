// swift-tools-version:5.9
import PackageDescription
#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let package = Package(
    name: "ChatMessageContent",
    platforms: [.macOS(.v10_13)],
    products: portableOnly ? [] : [.library(name: "ChatMessageContent", targets: ["ChatMessageContent"])],
    dependencies: portableOnly ? [] : [
        .package(name: "ChatCore", path: "../ChatCore"), .package(name: "ChatHistoryModel", path: "../ChatHistoryModel"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"), .package(name: "FeatureNavigation", path: "../FeatureNavigation"),
        .package(name: "HTMLBubbles", path: "../HTMLBubbles"), .package(name: "HostedRows", path: "../HostedRows"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"), .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "InputTextView", path: "../InputTextView"), .package(name: "InstantPageRendering", path: "../InstantPageRendering"),
        .package(name: "Loom", path: "../Loom"), .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "SceneEffects", path: "../SceneEffects"), .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"), .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"), .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputView", path: "../InputView"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ],
    targets: [
        .target(name: "ChatWalletTransferMotion"), .testTarget(name: "ChatWalletTransferMotionTests", dependencies: ["ChatWalletTransferMotion"]),
    ] + (portableOnly ? [] : [
        .target(
            name: "ChatMessageContent",
            dependencies: [
                "ChatWalletTransferMotion", .product(name: "ChatCore", package: "ChatCore"),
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
                .product(name: "TelegramUtils", package: "TelegramUtils"), .product(name: "InputView", package: "InputView"), .product(name: "LoomAppKit", package: "LoomAppKit"),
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
