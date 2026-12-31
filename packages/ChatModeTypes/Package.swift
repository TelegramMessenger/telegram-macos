// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1" && ((Context.environment["TELEGRAM_ENGINE"] ?? "").isEmpty || Context.environment["LOOM_ANDROID_HOST"] != nil)
#else
let portableOnly = true
#endif

let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false

let package: Package
if portableOnly && !hasEngine {
package = Package(
    name: "ChatModeTypes",
    targets: [
        .target(name: "PreviewRanges"),
        .testTarget(name: "PreviewRangesTests", dependencies: ["PreviewRanges"]),
    ])
} else {
package = Package(
    name: "ChatModeTypes",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MessageTypes", targets: ["MessageTypes"]),
        .library(name: "ChatPermissions", targets: ["ChatPermissions"]),
        .library(name: "ChatModeTypes", targets: ["ChatModeTypes"]),
    ],
    dependencies: [
        .package(path: "../Loom"), .package(path: "../LoomTelegram"), .package(path: "../SharedCore"), .package(path: "../InputDataUI"),
        .package(path: "../TelegramUtils"), .package(path: "../TelegramLinks"),
        .package(path: "../TelegramContext"), .package(path: "../TelegramTheme"), .package(path: "../AppAnalytics"),
        .package(path: "../TelegramMediaImages"), .package(path: "../InlineStickerLayer"),
        .package(path: "../OnDeviceSpeech"),
        .package(name: "InputView", path: "../InputView"),
        .package(path: "../TelegramRust"),
    ] + (portableOnly ? [] : [.package(name: "PlatformMac", path: "../PlatformMac")]),
    targets: [
        .target(name: "PreviewRanges"),
        .testTarget(name: "PreviewRangesTests", dependencies: ["PreviewRanges"]),
        .target(name: "MessageTypes", dependencies: ["SharedCore", .product(name: "LocalizedDateFormatting", package: "TelegramUtils"), "TelegramRust"]),
        .testTarget(name: "MessageTypesTests", dependencies: ["MessageTypes", "SharedCore"]),
        .target(name: "ChatPermissions", dependencies: [
            "SharedCore",
            .product(name: "LocalizedDateFormatting", package: "TelegramUtils"),
            .product(name: "RepliesPeerIds", package: "TelegramUtils"),
        ]),
        .testTarget(name: "ChatPermissionsTests", dependencies: ["ChatPermissions", .product(name: "AccountTestSupport", package: "TelegramContext"), "SharedCore", .product(name: "RepliesPeerIds", package: "TelegramUtils")]),
        .target(name: "ChatModeTypes", dependencies: [
            "ChatPermissions", "MessageTypes", "PreviewRanges", "SharedCore", "TelegramUtils", "TelegramLinks",
            "TelegramContext", "TelegramTheme", "TelegramMediaImages", "OnDeviceSpeech", "AppAnalytics", "InputDataUI",
            .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "ChatInputText", package: "InputView"), .product(name: "InlineText", package: "InlineStickerLayer"),
            "TelegramRust",
        ] + (portableOnly ? [] : [.product(name: "PlatformTextMac", package: "PlatformMac", condition: .when(platforms: [.macOS]))]), exclude: ["Loom"] + (portableOnly ? [] : ["Portable"]),
                plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "ChatModeTypesTests", dependencies: ["ChatModeTypes", "OnDeviceSpeech", "SharedCore", "TelegramTheme", "TelegramUtils"],
                    exclude: ["MessageDateFormatting/FormattingGolden.txt"]),
    ]
)
}
