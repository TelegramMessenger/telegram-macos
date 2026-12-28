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
        .product(name: "TelegramRust", package: "TelegramRust"),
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
if !portableOnly || !engine.isEmpty {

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
    ("HTMLBubbles", "../HTMLBubbles"),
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
        .package(name: "LoomAppKit", path: "../LoomAppKit"), .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ],
    targets: [
        chatListRules,
        chatListRulesTests,
        .target(
            name: "ChatListUI",
            dependencies: [
                .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"), .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
                "ChatListRules",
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
                "ChatListUI", .product(name: "AccountTestSupport", package: "TelegramContext"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "ChatHistoryModel", package: "ChatHistoryModel"),
                .product(name: "LocalAnimations", package: "LocalAnimations", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil), .product(name: "ThemeTestSupport", package: "TelegramTheme"), .product(name: "UITestSupport", package: "TelegramUtils"),
                .product(name: "TelegramMedia", package: "TelegramMedia"),
                .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomAppKit", package: "LoomAppKit"),
                .product(name: "LockdownMode", package: "LockdownMode"), .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"), .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            ],
            path: "Tests/ChatListUITests",
            linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]),
    ]
)
if portableOnly {
    let native = ["PlatformMac", "LoomAppKit"]
    package.dependencies.removeAll { native.contains($0.name ?? "") }
    for target in package.targets where target.name.hasPrefix("ChatListUI") {
        target.dependencies = target.dependencies.filter { if case let .productItem(name, _, _, _) = $0 { !native.contains(name) } else { true } } + [.product(name: "LoomSignalBridge", package: "SharedCore")]
    }
    package.targets.first { $0.name == "ChatListUITests" }?.exclude = ["ChatListFolderDragMotionMacTests.swift", "ChatListFolderDropFeedbackMacTests.swift", "ChatListFolderLoomSurfaceMacTests.swift", "ChatListFolderSwipeMacTests.swift", "ChatListLoomSelectionMacTests.swift", "ChatListSearchFieldMacTests.swift", "MainConnectingStatusChromeMacTests.swift"]
}
} else {
package = Package(name: "ChatListUI", dependencies: [.package(name: "TelegramRust", path: "../TelegramRust")], targets: [
    chatListRules,
    chatListRulesTests,
])
chatListRules.dependencies = [.product(name: "TelegramRust", package: "TelegramRust")]
chatListRules.sources = ["ChatListKeyboardSelection.swift", "ForumTopicActions.swift", "StoryRevealModel.swift", "ChatListFolderDropLanding.swift"]
chatListRulesTests.dependencies = ["ChatListRules"]
chatListRulesTests.sources = ["ChatListKeyboardSelectionTests.swift", "ForumTopicActionsTests.swift", "StoryRevealModelTests.swift"]
}
