// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1" && (Context.environment["TELEGRAM_ENGINE"] ?? "").isEmpty
#else
let portableOnly = true
#endif
let chatTranslation: Target = .target(
    name: "ChatTranslation",
    dependencies: [
        .product(name: "TranslationLanguages", package: "OnDeviceSpeech"),
        .product(name: "SharedCore", package: "SharedCore"),
    ])
let chatTranslationTests: Target = .testTarget(
    name: "ChatTranslationTests",
    dependencies: ["ChatTranslation", .product(name: "AccountTestSupport", package: "TelegramContext"), .product(name: "SharedCore", package: "SharedCore")])
let chatHistoryRules: Target = .target(
    name: "ChatHistoryRules",
    dependencies: [
        .product(name: "LoomCore", package: "Loom"),
        .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "RepliesPeerIds", package: "TelegramUtils"),
        .product(name: "SharedCore", package: "SharedCore"),
        .product(name: "TelegramContext", package: "TelegramContext"),
    ])
let chatHistoryRulesTests: Target = .testTarget(
    name: "ChatHistoryRulesTests",
    dependencies: [
        "ChatHistoryRules",
        .product(name: "LoomCore", package: "Loom"),
        .product(name: "RepliesPeerIds", package: "TelegramUtils"),
        .product(name: "SharedCore", package: "SharedCore"),
    ])
let portablePackages: [Package.Dependency] = ["Loom", "OnDeviceSpeech", "PlatformServices", "SharedCore", "TelegramContext", "TelegramUtils"].map { .package(name: $0, path: "../" + $0) }

let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false
let macPackages: [Package.Dependency] = portableOnly ? [] : [.package(name: "PlatformMac", path: "../PlatformMac")]
let macPlatform: [Target.Dependency] = portableOnly ? [] : [.product(name: "PlatformMac", package: "PlatformMac", condition: .when(platforms: [.macOS]))]

let package = Package(
    name: "ChatHistoryModel",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatHistoryModel", targets: ["ChatHistoryModel"]),
        .library(name: "ChatHistoryRules", targets: ["ChatHistoryRules"]),
        .library(name: "ChatTranslation", targets: ["ChatTranslation"]),
    ],
    dependencies: portablePackages + ["LoomTelegram", "InlineStickerLayer", "TelegramTheme", "ChatModeTypes", "MediaDecodeXPC", "TelegramMediaImages", "InputView", "AppAnalytics", "HiddenChats", "InputDataUI", "LocalAnimations", "TelegramHelpers", "TelegramMedia"].map { .package(name: $0, path: "../" + $0) } + macPackages,
    targets: [
        chatTranslation,
        chatTranslationTests,
        chatHistoryRules,
        chatHistoryRulesTests,
        .target(
            name: "ChatHistoryModel",
            dependencies: [
                "ChatHistoryRules",
                "ChatTranslation",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "ChatModeTypes", package: "ChatModeTypes", condition: nil),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages", condition: nil),
                .product(name: "ChatInputText", package: "InputView"), .product(name: "AppAnalytics", package: "AppAnalytics"),
            ] + ["SharedCore", "MediaDecodeXPC", "HiddenChats", "InputDataUI", "LocalAnimations", "TelegramHelpers", "TelegramMedia"].map { .product(name: $0, package: $0) } + macPlatform,
            path: "Sources/ChatHistoryModel",
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "ChatHistoryModelTests",
            dependencies: [
                "ChatHistoryModel",
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramUtils", package: "TelegramUtils"), .product(name: "UITestSupport", package: "TelegramUtils"),
                .product(name: "InputView", package: "InputView"),
            ],
            path: "Tests/ChatHistoryModelTests"),
    ]
)
if portableOnly && !hasEngine {
    package.products = [.library(name: "ChatHistoryRules", targets: ["ChatHistoryRules"]), .library(name: "ChatTranslation", targets: ["ChatTranslation"])]
    package.dependencies = portablePackages
    package.targets = [chatTranslation, chatTranslationTests, chatHistoryRules, chatHistoryRulesTests]
}
