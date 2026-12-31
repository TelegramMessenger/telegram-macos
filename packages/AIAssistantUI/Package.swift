// swift-tools-version:5.9

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let sharedTargets: [Target] = [
    .target(name: "AssistantMotion", dependencies: [.product(name: "PlatformServices", package: "PlatformServices"), .product(name: "TelegramRust", package: "TelegramRust")]),
    .testTarget(name: "AssistantMotionTests", dependencies: ["AssistantMotion", .product(name: "PlatformServices", package: "PlatformServices")]),
    .target(name: "AssistantRules"),
    .testTarget(name: "AssistantRulesTests", dependencies: ["AssistantRules"]),
    .executableTarget(name: "WidgetHTMLCompiler"),
    .plugin(name: "WidgetHTMLPlugin", capability: .buildTool(), dependencies: ["WidgetHTMLCompiler"]),
]

let package: Package
if portableOnly {
package = Package(
    name: "AIAssistantUI",
    dependencies: [.package(path: "../Loom"), .package(path: "../PlatformServices"), .package(path: "../TelegramRust")],
    targets: sharedTargets + [
        .target(name: "AIAssistantUI", dependencies: ["AssistantMotion", .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), "PlatformServices", .product(name: "TelegramRust", package: "TelegramRust")],
                path: "Sources/AIAssistantUI/DuckWire"),
        .target(name: "DuckMemory", path: "Tests/DuckMemory"),
        .testTarget(name: "AIAssistantUITests", dependencies: [.product(name: "LoomApp", package: "Loom"), "AIAssistantUI", "DuckMemory", "PlatformServices"], path: "Tests/AIAssistantUITests/DuckWire"),
    ]
)
} else {
let deps: [(String, String)] = [
    ("ChatCore", "../ChatCore"),
    ("DocumentXPC", "../DocumentXPC"),
    ("MediaDecodeXPC", "../MediaDecodeXPC"),
    ("SharedCore", "../SharedCore"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("HTMLBubbles", "../HTMLBubbles"),
    ("InstantPageRendering", "../InstantPageRendering"),
    ("InputDataUI", "../InputDataUI"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("LocalAgent", "../../tools/agent-harness/Packages/LocalAgent"),
    ("LockdownMode", "../LockdownMode"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("LoomTelegramAPI", "../LoomTelegramAPI"),
    ("LoomWidgets", "../LoomWidgets"),
    ("NeuralActivityViews", "../NeuralActivityViews"),
    ("TelegramCoreBackend", "../TelegramCoreBackend"),
]

package = Package(
    name: "AIAssistantUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AIAssistantUI", targets: ["AIAssistantUI"]),
    ],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
        .package(name: "ChatHistoryModel", path: "../ChatHistoryModel"),
        .package(name: "InputView", path: "../InputView"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: sharedTargets + [
        .target(
            name: "AIAssistantUI",
            dependencies: [
                "AssistantMotion", "AssistantRules",
                .product(name: "ChatHistoryModel", package: "ChatHistoryModel"),
                .product(name: "ChatTranslation", package: "ChatHistoryModel"),
                .product(name: "LoomAssetClient", package: "Loom"),
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "TelegramRust", package: "TelegramRust"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/AIAssistantUI",
            exclude: ["Loom", "WidgetHTML"], resources: [.copy("Resources/DictatorLogo.png"), .copy("Resources/DictatorMark.png")], plugins: [
                .plugin(name: "LoomScreensPlugin", package: "LoomTelegram"),
                .plugin(name: "WidgetHTMLPlugin"),
            ]),
        .testTarget(
            name: "AIAssistantUITests",
            dependencies: [
                "AIAssistantUI", .product(name: "AccountTestSupport", package: "TelegramContext"),
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "LocalAgent", package: "LocalAgent"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                .product(name: "UITestSupport", package: "TelegramUtils"),
            ],
            path: "Tests/AIAssistantUITests")
    ]
)
}
