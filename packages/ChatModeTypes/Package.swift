// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if !portableOnly {
package = Package(
    name: "ChatModeTypes",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MessageTypes", targets: ["MessageTypes"]),
        .library(name: "ChatPermissions", targets: ["ChatPermissions"]),
        .library(name: "ChatModeTypes", targets: ["ChatModeTypes"]),
    ],
    dependencies: [
        .package(path: "../Loom"), .package(path: "../SharedCore"),
        .package(path: "../TelegramUtils"), .package(path: "../TelegramLinks"),
        .package(path: "../TelegramContext"), .package(path: "../TelegramTheme"),
        .package(path: "../TelegramMediaImages"), .package(path: "../InlineStickerLayer"),
        .package(path: "../OnDeviceSpeech"),
        .package(name: "InputView", path: "../InputView"), .package(name: "PlatformMac", path: "../PlatformMac"),
    ],
    targets: [
        .target(name: "PreviewRanges"),
        .testTarget(name: "PreviewRangesTests", dependencies: ["PreviewRanges"]),
        .target(name: "MessageTypes", dependencies: ["SharedCore", .product(name: "LocalizedDateFormatting", package: "TelegramUtils")]),
        .testTarget(name: "MessageTypesTests", dependencies: ["MessageTypes", "SharedCore"]),
        .target(name: "ChatPermissions", dependencies: [
            "SharedCore",
            .product(name: "LocalizedDateFormatting", package: "TelegramUtils"),
            .product(name: "RepliesPeerIds", package: "TelegramUtils"),
        ]),
        .testTarget(name: "ChatPermissionsTests", dependencies: ["ChatPermissions", "SharedCore"]),
        .target(name: "ChatModeTypes", dependencies: [
            "ChatPermissions", "MessageTypes", "PreviewRanges", "SharedCore", "TelegramUtils", "TelegramLinks",
            "TelegramContext", "TelegramTheme", "TelegramMediaImages", "OnDeviceSpeech",
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "ChatInputText", package: "InputView"), .product(name: "InlineText", package: "InlineStickerLayer"),
            .product(name: "PlatformTextMac", package: "PlatformMac", condition: .when(platforms: [.macOS])),
        ]),
        .testTarget(name: "ChatModeTypesTests", dependencies: ["ChatModeTypes", "SharedCore", "TelegramTheme", "TelegramUtils"],
                    exclude: ["MessageDateFormatting/FormattingGolden.txt"]),
    ]
)
} else {
let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false
package = Package(
    name: "ChatModeTypes",
    products: hasEngine ? [.library(name: "MessageTypes", targets: ["MessageTypes"])] : [],
    dependencies: hasEngine ? [.package(path: "../SharedCore"), .package(path: "../TelegramUtils")] : [],
    targets: [
        .target(name: "PreviewRanges"),
        .testTarget(name: "PreviewRangesTests", dependencies: ["PreviewRanges"]),
    ] + (hasEngine ? [
        .target(name: "MessageTypes", dependencies: ["SharedCore", .product(name: "LocalizedDateFormatting", package: "TelegramUtils")]),
        .testTarget(name: "MessageTypesTests", dependencies: ["MessageTypes", "SharedCore"]),
        .target(name: "ChatPermissions", dependencies: [
            "SharedCore",
            .product(name: "LocalizedDateFormatting", package: "TelegramUtils"),
            .product(name: "RepliesPeerIds", package: "TelegramUtils"),
        ]),
        .testTarget(name: "ChatPermissionsTests", dependencies: ["ChatPermissions", "SharedCore"]),
    ] : []))
}
