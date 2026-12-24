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
        .library(name: "ChatPermissions", targets: ["ChatPermissions"]),
        .library(name: "ChatModeTypes", targets: ["ChatModeTypes"]),
    ],
    dependencies: [
        .package(path: "../Loom"), .package(path: "../SharedCore"),
        .package(path: "../TelegramUtils"), .package(path: "../TelegramLinks"),
        .package(path: "../TelegramContext"), .package(path: "../TelegramTheme"),
        .package(path: "../TelegramMediaImages"), .package(path: "../InlineStickerLayer"),
        .package(path: "../OnDeviceSpeech"),
        .package(name: "InputView", path: "../InputView"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ],
    targets: [
        .target(name: "PreviewRanges"),
        .testTarget(name: "PreviewRangesTests", dependencies: ["PreviewRanges"]),
        .target(name: "ChatPermissions", dependencies: [
            "SharedCore",
            .product(name: "LocalizedDateFormatting", package: "TelegramUtils"),
            .product(name: "RepliesPeerIds", package: "TelegramUtils"),
        ]),
        .testTarget(name: "ChatPermissionsTests", dependencies: ["ChatPermissions", "SharedCore"]),
        .target(name: "ChatModeTypes", dependencies: [
            "ChatPermissions", "PreviewRanges", "SharedCore", "TelegramUtils", "TelegramLinks",
            "TelegramContext", "TelegramTheme", "TelegramMediaImages", "InlineStickerLayer", "OnDeviceSpeech",
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LocalizedDateFormatting", package: "TelegramUtils"), .product(name: "InputView", package: "InputView"),
        ]),
        .testTarget(name: "ChatModeTypesTests", dependencies: ["ChatModeTypes", "SharedCore", "TelegramTheme", "TelegramUtils", .product(name: "LoomAppKit", package: "LoomAppKit")],
                    exclude: ["MessageDateFormatting/FormattingGolden.txt"]),
    ]
)
} else {
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let engineModules: [Target.Dependency] = ["Postbox", "TelegramCore"].map { .product(name: $0, package: "TelegramEngine") }
let chatPermissions: Target = .target(name: "ChatPermissions", dependencies: engineModules)
chatPermissions.exclude = ["GroupPermissions.swift", "Strings+ChatPermissions.swift"]
package = Package(
    name: "ChatModeTypes",
    dependencies: engine.isEmpty ? [] : [.package(name: "TelegramEngine", path: engine)],
    targets: [
        .target(name: "PreviewRanges"),
        .testTarget(name: "PreviewRangesTests", dependencies: ["PreviewRanges"]),
    ] + (engine.isEmpty ? [] : [
        chatPermissions,
        .testTarget(name: "ChatPermissionsTests", dependencies: ["ChatPermissions"] + engineModules),
    ]))
}
