// swift-tools-version:5.9

import PackageDescription
import Foundation

let loom: Package.Dependency = .package(name: "Loom", path: "../Loom")
let platformServices: Target.Dependency = .product(name: "PlatformServices", package: "PlatformServices")
let textLayout: [Target.Dependency] = [.product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), platformServices]
let rules: [Target] = [
    .target(name: "RichMessageLayout", dependencies: textLayout),
    .testTarget(name: "RichMessageLayoutTests", dependencies: ["RichMessageLayout"] + textLayout),
    .target(name: "BubbleText", dependencies: textLayout),
    .testTarget(name: "BubbleTextTests", dependencies: ["BubbleText"] + textLayout),
    .target(name: "ChatDrawnRules", dependencies: [platformServices]),
    .testTarget(name: "ChatDrawnRulesTests", dependencies: ["ChatDrawnRules", platformServices, .product(name: "PlatformTestSupport", package: "PlatformServices")]),
    .target(name: "LinkProgressHit", dependencies: [platformServices]),
    .testTarget(name: "LinkProgressHitTests", dependencies: ["LinkProgressHit"]),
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
    products: [.library(name: "ChatCompactRules", targets: ["ChatCompactRules"]), .library(name: "ChatDrawnRules", targets: ["ChatDrawnRules"])],
    dependencies: [loom, .package(path: "../PlatformServices")],
    targets: rules
)
} else {
let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("TelegramMedia", "../TelegramMedia"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("ChatCore", "../ChatCore"),
    ("DocumentXPC", "../DocumentXPC"),
    ("InstantPageRendering", "../InstantPageRendering"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatMessageContent", "../ChatMessageContent"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("HostedRows", "../HostedRows"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("InputDataUI", "../InputDataUI"),
    ("InputTextView", "../InputTextView"),
    ("LocalAnimations", "../LocalAnimations"),
    ("LoomTelegram", "../LoomTelegram"),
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
        .library(name: "ChatDrawnRules", targets: ["ChatDrawnRules"]),
    ],
    dependencies: [
        loom, .package(path: "../PlatformServices"),
        .package(name: "InputView", path: "../InputView"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: rules + [
        .target(
            name: "ChatCompactRows",
            dependencies: [
                "BubbleText", "ChatCompactRules", "ChatDrawnRules", "LinkProgressHit", "ReactionsLayout", "RichMessageLayout",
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
