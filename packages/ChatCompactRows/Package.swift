// swift-tools-version:5.9

import PackageDescription
import Foundation

let compactRules: [Target] = [
    .target(name: "ChatCompactRules"),
    .testTarget(name: "ChatCompactRulesTests", dependencies: ["ChatCompactRules"]),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if portableOnly {
package = Package(
    name: "ChatCompactRows",
    products: [.library(name: "ChatCompactRules", targets: ["ChatCompactRules"])],
    targets: compactRules
)
} else {
let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("TelegramMedia", "../TelegramMedia"),
    ("ChatCore", "../ChatCore"),
    ("ChatDrawnRows", "../ChatDrawnRows"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("HTMLBubbles", "../HTMLBubbles"),
    ("HostedRows", "../HostedRows"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("InputDataUI", "../InputDataUI"),
    ("InputTextView", "../InputTextView"),
    ("LocalAnimations", "../LocalAnimations"),
    ("LoomWidgets", "../LoomWidgets"),
    ("NeuralActivityViews", "../NeuralActivityViews"),
    ("TelegramHelpers", "../TelegramHelpers"),
    ("SharedCore", "../SharedCore"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramUtils", "../TelegramUtils"),
    ("UniqueGiftBackground", "../UniqueGiftBackground"),
]

package = Package(
    name: "ChatCompactRows",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatCompactRows", targets: ["ChatCompactRows"]),
        .library(name: "ChatCompactRules", targets: ["ChatCompactRules"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "InputView", path: "../InputView"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: compactRules + [
        .target(
            name: "ChatCompactRows",
            dependencies: [
                "ChatCompactRules",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer"), .product(name: "InputView", package: "InputView"),
            ] + deps.map { .product(name: $0.0, package: $0.0) },
            path: "Sources/ChatCompactRows",
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]
        ),
    ]
)
}
