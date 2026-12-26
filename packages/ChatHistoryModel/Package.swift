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
    dependencies: [
        .product(name: "AccountTestSupport", package: "SharedCore"),
        "ChatTranslation", .product(name: "SharedCore", package: "SharedCore")])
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
let portablePackages: [Package.Dependency] = [
    .package(name: "Loom", path: "../Loom"),
    .package(name: "OnDeviceSpeech", path: "../OnDeviceSpeech"),
    .package(name: "PlatformServices", path: "../PlatformServices"),
    .package(name: "SharedCore", path: "../SharedCore"),
    .package(name: "TelegramContext", path: "../TelegramContext"),
    .package(name: "TelegramUtils", path: "../TelegramUtils"),
]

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
    dependencies: portablePackages + [
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
        .package(name: "InputView", path: "../InputView"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "HiddenChats", path: "../HiddenChats"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "LocalAnimations", path: "../LocalAnimations"),
        .package(name: "TelegramHelpers", path: "../TelegramHelpers"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
    ] + macPackages,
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
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "ChatModeTypes", package: "ChatModeTypes", condition: nil),
                .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages", condition: nil),
                .product(name: "ChatInputText", package: "InputView"), .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "HiddenChats", package: "HiddenChats"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LocalAnimations", package: "LocalAnimations"),
                .product(name: "TelegramHelpers", package: "TelegramHelpers"),
                .product(name: "TelegramMedia", package: "TelegramMedia"),
            ] + macPlatform,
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
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "InputView", package: "InputView"),
            ],
            path: "Tests/ChatHistoryModelTests"),
    ]
)
if portableOnly && !hasEngine {
    package.products = [.library(name: "ChatHistoryRules", targets: ["ChatHistoryRules"]), .library(name: "ChatTranslation", targets: ["ChatTranslation"])]
    package.dependencies = portablePackages
    package.targets = [chatTranslation, chatTranslationTests, chatHistoryRules, chatHistoryRulesTests]
}
