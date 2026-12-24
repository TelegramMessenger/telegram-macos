// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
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
    dependencies: ["ChatTranslation", .product(name: "SharedCore", package: "SharedCore")])

let package = Package(
    name: "ChatHistoryModel",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatHistoryModel", targets: ["ChatHistoryModel"]),
        .library(name: "ChatTranslation", targets: ["ChatTranslation"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "OnDeviceSpeech", path: "../OnDeviceSpeech"),
        .package(name: "PlatformMac", path: "../PlatformMac"), .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
        .package(name: "InputDataUI", path: "../InputDataUI"), .package(name: "InputView", path: "../InputView"),
    ],
    targets: [
        chatTranslation,
        chatTranslationTests,
        .target(
            name: "ChatHistoryModel",
            dependencies: [
                "ChatTranslation",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "MacMedia", package: "PlatformMac"), .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "ChatModeTypes", package: "ChatModeTypes", condition: nil),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil), .product(name: "InputView", package: "InputView"),
            ],
            path: "Sources/ChatHistoryModel",
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "ChatHistoryModelTests",
            dependencies: [
                "ChatHistoryModel",
                .product(name: "LoomCore", package: "Loom"), .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "InputView", package: "InputView"),
            ],
            path: "Tests/ChatHistoryModelTests"),
    ]
)
if portableOnly {
    package.products = [.library(name: "ChatTranslation", targets: ["ChatTranslation"])]
    package.dependencies = [.package(name: "OnDeviceSpeech", path: "../OnDeviceSpeech"), .package(name: "SharedCore", path: "../SharedCore")]
    package.targets = [chatTranslation, chatTranslationTests]
}
