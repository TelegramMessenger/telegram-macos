// swift-tools-version:5.9

import PackageDescription
import Foundation

let loom: Package.Dependency = .package(name: "Loom", path: "../Loom")
let compactRules: [Target] = [
    .target(name: "ChatCompactRules"),
    .testTarget(name: "ChatCompactRulesTests", dependencies: ["ChatCompactRules"]),
    .target(name: "ReactionsLayout", dependencies: [
        .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
    ]),
    .testTarget(name: "ReactionsLayoutTests", dependencies: [
        "ReactionsLayout", .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
    ], linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if portableOnly && Context.environment["TELEGRAM_ENGINE"]?.isEmpty != false {
package = Package(
    name: "ChatCompactRows",
    products: [.library(name: "ChatCompactRules", targets: ["ChatCompactRules"])],
    dependencies: [loom],
    targets: compactRules
)
} else {
let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("TelegramMedia", "../TelegramMedia"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("ChatCore", "../ChatCore"),
    ("ChatDrawnRows", "../ChatDrawnRows"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatMessageContent", "../ChatMessageContent"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("FeatureNavigation", "../FeatureNavigation"),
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
        loom,
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "InputView", path: "../InputView"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: compactRules + [
        .target(
            name: "ChatCompactRows",
            dependencies: [
                "ChatCompactRules", "ReactionsLayout",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "InputView", package: "InputView"),
            ] + deps.map { .product(name: $0.0, package: $0.0) },
            path: "Sources/ChatCompactRows",
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]
        ),
        .testTarget(name: "ChatCompactRowsTests", dependencies: ["ChatCompactRows", "SharedCore"]),
    ]
)
}
