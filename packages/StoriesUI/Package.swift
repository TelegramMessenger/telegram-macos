// swift-tools-version:5.9

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let rules: [Target] = [
    .target(name: "StoryViewerPolicy"),
    .testTarget(name: "StoryViewerPolicyTests", dependencies: ["StoryViewerPolicy"]),
    .target(name: "StoryRules", dependencies: [.product(name: "LoomCore", package: "Loom"), "PlatformServices"]),
    .testTarget(name: "StoryRulesTests", dependencies: ["StoryRules", .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomCore", package: "Loom")],
                linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]),
]
let shared: [Package.Dependency] = [.package(name: "Loom", path: "../Loom"), .package(name: "PlatformServices", path: "../PlatformServices")]

let package: Package
if portableOnly {
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let engineModules: [Target.Dependency] = ["Postbox", "RangeSet", "SwiftSignalKit", "TelegramCore"].map { .product(name: $0, package: "TelegramEngine") }
package = Package(
    name: "StoriesUI",
    dependencies: shared + (engine.isEmpty ? [] : [.package(name: "TelegramEngine", path: engine), .package(name: "Strings", path: "../Strings")]),
    targets: rules + (engine.isEmpty ? [] : [
        .target(name: "StoryContent", dependencies: [.product(name: "LoomCore", package: "Loom"), .product(name: "Strings", package: "Strings")] + engineModules),
        .testTarget(name: "StoryContentTests", dependencies: [
            "StoryContent", .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
            .product(name: "EncryptionProvider", package: "TelegramEngine"), .product(name: "NetworkPrimitives", package: "TelegramEngine"),
        ] + engineModules),
    ])
)
} else {
let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("AppAnalytics", "../AppAnalytics"),
    ("InputTextView", "../InputTextView"),
    ("MediaPlayerCore", "../MediaPlayerCore"),
    ("LottiePlayer", "../LottiePlayer"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramMedia", "../TelegramMedia"),
    ("ChatCore", "../ChatCore"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("TelegramCallsCore", "../TelegramCallsCore"),
    ("TelegramMediaPlayer", "../../submodules/telegram-ios/submodules/MediaPlayer"),
]

package = Package(
    name: "StoriesUI",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "StoriesUI", targets: ["StoriesUI"])],
    dependencies: shared + [
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "InputView", path: "../InputView"), .package(name: "LoomAppKit", path: "../LoomAppKit"), .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: rules + [
        .target(name: "StoryContent", dependencies: [.product(name: "LoomCore", package: "Loom"), .product(name: "SharedCore", package: "SharedCore")]),
        .testTarget(name: "StoryContentTests", dependencies: [
            "StoryContent", .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "SharedCore", package: "SharedCore"),
        ]),
        .target(
            name: "StoriesUI",
            dependencies: [
                .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
                "StoryContent", "StoryRules", "StoryViewerPolicy", .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"), .product(name: "InputView", package: "InputView"), .product(name: "PlatformServices", package: "PlatformServices"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/StoriesUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "StoriesUITests",
            dependencies: [
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                "StoriesUI", "StoryContent",
                .product(name: "ChatCore", package: "ChatCore"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "InputTextView", package: "InputTextView"), .product(name: "InputView", package: "InputView"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ],
            path: "Tests/StoriesUITests"),
    ]
)
}
