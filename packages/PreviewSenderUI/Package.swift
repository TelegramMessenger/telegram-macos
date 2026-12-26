// swift-tools-version:5.9

import PackageDescription

let rules: [Target] = [
    .target(name: "PreviewSenderRules", dependencies: [.product(name: "LoomCore", package: "Loom"), "LoomTelegram"]),
    .testTarget(name: "PreviewSenderRulesTests", dependencies: ["PreviewSenderRules", .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomCore", package: "Loom")]),
]
let loom: [Package.Dependency] = [.package(name: "Loom", path: "../Loom"), .package(name: "LoomTelegram", path: "../LoomTelegram")]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false

let package: Package
if portableOnly && !hasEngine {
package = Package(name: "PreviewSenderUI", dependencies: loom, targets: rules)
} else {
let deps: [(String, String)] = [
    ("LoomTelegramAPI", "../LoomTelegramAPI"),
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramMedia", "../TelegramMedia"),
    ("ChatCore", "../ChatCore"),
    ("ChatInputPanel", "../ChatInputPanel"),
    ("ChatMessageContent", "../ChatMessageContent"),
    ("TelegramHelpers", "../TelegramHelpers"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("InputTextView", "../InputTextView"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
]

package = Package(
    name: "PreviewSenderUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PreviewSenderUI", targets: ["PreviewSenderUI"]),
    ],
    dependencies: loom + [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"), .package(name: "InputView", path: "../InputView"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: rules + [
        .target(
            name: "PreviewSenderUI",
            dependencies: [
                "PreviewSenderRules",
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "PlatformServices", package: "PlatformServices"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PreviewSenderUI",
            exclude: ["Loom"],
            sources: [
                "CanCollage.swift",
                "MediaGroupPreviewRowItem.swift",
                "MediaPreviewRowItem.swift",
                "PreviewSenderChildAction.swift",
                "PreviewSenderSession.swift",
                "PreviewSenderLoomScreens.swift",
                "Strings+PreviewSenderUI.swift",
            ],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "PreviewSenderUITests",
            dependencies: [
                "PreviewSenderRules", "PreviewSenderUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ]),
    ]
)
}
