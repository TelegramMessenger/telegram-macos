// swift-tools-version:5.9

import Foundation
import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""

let chatListRules: Target = .target(
    name: "ChatListRules",
    dependencies: [
        .product(name: "LoomCore", package: "Loom"),
        .product(name: "LoomUI", package: "Loom"),
        .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "SharedCore", package: "SharedCore"),
    ])
let chatListRulesTests: Target = .testTarget(
    name: "ChatListRulesTests",
    dependencies: [
        "ChatListRules",
        .product(name: "LoomCore", package: "Loom"),
        .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "SharedCore", package: "SharedCore"),
    ])

let package: Package
if !portableOnly {

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("TelegramUtils", "../TelegramUtils"),
    ("HiddenChats", "../HiddenChats"),
    ("LottiePlayer", "../LottiePlayer"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("LocalAnimations", "../LocalAnimations"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("AppAnalytics", "../AppAnalytics"),
]

package = Package(
    name: "ChatListUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatListUI", targets: ["ChatListUI"]),
    ],
    dependencies: [
        .package(name: "LockdownMode", path: "../LockdownMode"), .package(name: "PlatformMac", path: "../PlatformMac"),
    ] + deps.map { .package(name: $0.0, path: $0.1) } + [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(name: "InputView", path: "../InputView"), .package(name: "LoomAppKit", path: "../LoomAppKit"), .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
    ],
    targets: [
        chatListRules,
        chatListRulesTests,
        .target(name: "StoryStripInput"),
        .testTarget(name: "StoryStripInputTests", dependencies: ["StoryStripInput"]),
        .target(
            name: "ChatListUI",
            dependencies: [
                .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
                "ChatListRules",
                "StoryStripInput",
                .product(name: "LockdownDialogs", package: "LockdownMode"),
                .product(name: "LoomAssetClient", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "LoomNavigation", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/ChatListUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "ChatListUITests",
            dependencies: [.product(name: "PlatformMac", package: "PlatformMac"),
                "ChatListUI",
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramCoreBackend", package: "TelegramCoreBackend"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "ChatHistoryModel", package: "ChatHistoryModel"),
                .product(name: "LocalAnimations", package: "LocalAnimations", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramMedia", package: "TelegramMedia"),
                .product(name: "LoomCompiler", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ],
            path: "Tests/ChatListUITests"),
    ]
)
} else {
package = Package(name: "ChatListUI", targets: [
    chatListRules,
    chatListRulesTests,
    .target(name: "StoryStripInput"),
    .testTarget(name: "StoryStripInputTests", dependencies: ["StoryStripInput"]),
])
if engine.isEmpty {
    chatListRules.dependencies = []
    chatListRules.sources = ["ChatListKeyboardSelection.swift", "ForumTopicActions.swift", "StoryRevealModel.swift"]
    chatListRulesTests.dependencies = ["ChatListRules"]
    chatListRulesTests.sources = ["ChatListKeyboardSelectionTests.swift", "ForumTopicActionsTests.swift", "StoryRevealModelTests.swift"]
} else {
    package.products = [.library(name: "ChatListRules", targets: ["ChatListRules"])]
    package.dependencies = ["Loom", "PlatformServices", "SharedCore"].map { .package(name: $0, path: "../" + $0) }
}
}
