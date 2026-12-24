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
let loom: Package.Dependency = .package(name: "Loom", path: "../Loom")
let previewShared: [Target.Dependency] = portableOnly
    ? [.product(name: "FoundationUtils", package: "FoundationUtils"), .product(name: "Strings", package: "Strings")]
    : [.product(name: "SharedCore", package: "SharedCore")]
let previewLayout: [Target.Dependency] = [.product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices")] + previewShared
let previewLayoutTests: [Target.Dependency] = ["LinkPreviewLayout", .product(name: "LoomCore", package: "Loom")] + previewLayout
let engineModules: [Target.Dependency] = modules.map { .product(name: $0, package: $0) }
let emojiDependencies: [Target.Dependency] = withEngine ? engineProducts + engineModules : []
let emojiTestDependencies: [Target.Dependency] = withEngine ? ["EmojiAnimations"] + engineProducts : ["EmojiAnimations"]
let modulePackages: [Package.Dependency] = modules.map { .package(name: $0, path: "../" + $0) }
let enginePackages: [Package.Dependency] = engine.isEmpty ? [] : [.package(name: "TelegramEngine", path: engine)]
let portablePackages: [Package.Dependency] = [loom] + modulePackages + enginePackages
let portableTargets: [Target] = [
    .target(name: "ChatWalletTransferMotion"), .testTarget(name: "ChatWalletTransferMotionTests", dependencies: ["ChatWalletTransferMotion"]),
    .target(name: "LinkPreviewLayout", dependencies: previewLayout),
    .testTarget(name: "LinkPreviewLayoutTests", dependencies: previewLayoutTests),
    .target(name: "EmojiAnimations", dependencies: emojiDependencies,
            exclude: withEngine ? [] : ["DiceCache.swift", "EmojiPayloadData.swift", "StickerPackReader.swift"]),
    .testTarget(name: "EmojiAnimationsTests", dependencies: emojiTestDependencies,
                exclude: withEngine ? [] : ["EmojiConfigurationTests.swift", "StickerPackReaderTests.swift"]),
]
let package = Package(
    name: "ChatMessageContent",
    platforms: [.macOS(.v10_13)],
    products: portableOnly ? [] : [.library(name: "ChatMessageContent", targets: ["ChatMessageContent"])],
    dependencies: portableOnly ? portablePackages : [
        .package(name: "ChatCore", path: "../ChatCore"), .package(name: "ChatHistoryModel", path: "../ChatHistoryModel"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"), .package(name: "FeatureNavigation", path: "../FeatureNavigation"),
        .package(name: "HostedRows", path: "../HostedRows"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"), .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "InputTextView", path: "../InputTextView"), .package(name: "InstantPageRendering", path: "../InstantPageRendering"),
        loom, .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"), .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"), .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputView", path: "../InputView"),
    ],
    targets: portableTargets + (portableOnly ? [] : [
        .target(
            name: "ChatMessageContent",
            dependencies: [
                "ChatWalletTransferMotion", "EmojiAnimations", "LinkPreviewLayout", .product(name: "ChatCore", package: "ChatCore"),
                .product(name: "ChatHistoryModel", package: "ChatHistoryModel"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                .product(name: "HostedRows", package: "HostedRows"),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "InputTextView", package: "InputTextView"),
                .product(name: "InstantPageRendering", package: "InstantPageRendering"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramMedia", package: "TelegramMedia"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"), .product(name: "ChatInputText", package: "InputView"),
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
            .product(name: "TelegramTheme", package: "TelegramTheme"),
        ]),
    ])
)
