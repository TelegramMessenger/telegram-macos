// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let standalone = portableOnly && Context.environment["TELEGRAM_ENGINE"]?.isEmpty != false
let platformServices: Target.Dependency = .product(name: "PlatformServices", package: "PlatformServices")
let rust: Target.Dependency = .product(name: "TelegramRust", package: "TelegramRust")
let loomText: [Target.Dependency] = [.product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom")]
let layoutTargets: [Target] = [
    .target(name: "RichTextPasteCore", dependencies: [rust]),
    .testTarget(name: "RichTextPasteCoreTests", dependencies: ["RichTextPasteCore"]),
    .target(name: "CaptionText", dependencies: loomText + [rust] + (standalone ? [.product(name: "FoundationUtils", package: "FoundationUtils")] : [.product(name: "SharedCore", package: "SharedCore")])),
    .testTarget(name: "CaptionTextTests", dependencies: ["CaptionText"] + loomText),
    .target(name: "MessageSelection", dependencies: [platformServices, .product(name: "LoomApp", package: "Loom")]),
    .testTarget(name: "MessageSelectionTests", dependencies: ["MessageSelection", platformServices] + loomText),
]

let macPackages: [Package.Dependency] = portableOnly ? [] : [.package(name: "LoomAppKit", path: "../LoomAppKit")]

let macEditorTests = [
    "CaptionBlocksInkTests.swift", "EditingSessionTextEffectTests.swift", "LoomInputControlLimitTests.swift", "LoomInputControlLinesTests.swift", "LoomInputControlPlaceholderTests.swift",
    "LoomInputFieldScrollTests.swift", "LoomSecretInputAgentScreenTests.swift", "RichTextPasteParityTests.swift",
]

let package: Package
if !standalone {
package = Package(
    name: "InputTextView",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InputTextView", targets: ["InputTextView"]),
    ],
    dependencies: [
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "OnDeviceSpeech", path: "../OnDeviceSpeech"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "FeatureNavigation", path: "../FeatureNavigation"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "InputView", path: "../InputView"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ] + (portableOnly ? [.package(name: "PlatformIsolation", path: "../PlatformIsolation")] : []) + macPackages,
    targets: layoutTargets + [
        .target(
            name: "InputTextView",
            dependencies: [
                "CaptionText",
                "MessageSelection",
                "RichTextPasteCore", rust,
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
                .product(name: "OnDeviceSpeech", package: "OnDeviceSpeech"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
                .product(name: "LottiePlayer", package: "LottiePlayer", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"),
            ],
            path: "Sources/InputTextView",
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "InputTextViewModelTests",
            dependencies: [
                "InputTextView",
                "RichTextPasteCore",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InlineText", package: "InlineStickerLayer"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"),
            ] + (portableOnly ? [
                .product(name: "CLoomHost", package: "Loom"), .product(name: "LoomNavigation", package: "Loom"), .product(name: "LoomSpelling", package: "Loom"),
                .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "LoomSignalBridge", package: "SharedCore"), .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "IsolatedServiceChecks", package: "PlatformIsolation"), .product(name: "UITestSupport", package: "TelegramUtils"),
            ] : []), exclude: portableOnly ? [] : ["MessageFieldTests.swift"], swiftSettings: Context.environment["TELEGRAM_RUST_STANDALONE"] != "1" ? [.define("LOOM_WINDOW_LIBRARY")] : []),
        .testTarget(
            name: "InputTextViewTests",
            dependencies: [
                "InputTextView",
                "RichTextPasteCore",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "UITestSupport", package: "TelegramUtils"), .product(name: "ThemeTestSupport", package: "TelegramTheme"),
                .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "ChatInputText", package: "InputView"), .product(name: "InputView", package: "InputView"),
            ] + (portableOnly ? [
                .product(name: "LoomNavigation", package: "Loom"),
                .product(name: "LoomSignalBridge", package: "SharedCore"), .product(name: "PlatformServices", package: "PlatformServices"),
            ] : [.product(name: "LoomAppKit", package: "LoomAppKit")]), exclude: portableOnly ? macEditorTests : []),
    ]
)
} else {
package = Package(
    name: "InputTextView",
    dependencies: [.package(name: "FoundationUtils", path: "../FoundationUtils"), .package(name: "Loom", path: "../Loom"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramRust", path: "../TelegramRust")],
    targets: layoutTargets
)
}
