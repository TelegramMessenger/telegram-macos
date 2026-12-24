// swift-tools-version:5.9

import PackageDescription

let platformServices: Package.Dependency = .package(name: "PlatformServices", path: "../PlatformServices")
let drawnTargets: [Target] = [
    .target(name: "ChatDrawnRules", dependencies: [.product(name: "PlatformServices", package: "PlatformServices")]),
    .testTarget(name: "ChatDrawnRulesTests", dependencies: ["ChatDrawnRules", .product(name: "PlatformServices", package: "PlatformServices")]),
    .target(name: "LinkProgressHit", dependencies: [.product(name: "PlatformServices", package: "PlatformServices")]),
    .testTarget(name: "LinkProgressHitTests", dependencies: ["LinkProgressHit"]),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if !portableOnly {
package = Package(
    name: "ChatDrawnRows", platforms: [.macOS(.v10_13)], products: [
        .library(name: "ChatDrawnRows", targets: ["ChatDrawnRows"]),
        .library(name: "ChatDrawnRules", targets: ["ChatDrawnRules"]),
    ],
    dependencies: [
        .package(path: "../Loom"), .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(path: "../LoomTelegram"), .package(path: "../SharedCore"), .package(path: "../ChatCore"), .package(path: "../TelegramHelpers"),
        .package(path: "../TelegramMedia"), .package(path: "../ChatHistoryModel"), .package(path: "../ChatModeTypes"),
        .package(path: "../DocumentXPC"), .package(path: "../HostedRows"), .package(path: "../InlineStickerLayer"), .package(path: "../InputDataUI"),
        .package(path: "../InputTextView"), .package(path: "../InstantPageRendering"), .package(path: "../LocalAnimations"),
        .package(path: "../TelegramContext"), .package(path: "../TelegramTheme"), .package(path: "../TelegramUtils"),
        .package(path: "../UniqueGiftBackground"),
        .package(name: "InputView", path: "../InputView"), platformServices,
    ],
    targets: drawnTargets + [
        .target(name: "ChatDrawnRows", dependencies: [
            "ChatDrawnRules", "LinkProgressHit", "LoomTelegram", "SharedCore", "ChatCore", "TelegramHelpers", "TelegramMedia", "ChatHistoryModel", "ChatModeTypes",
            "DocumentXPC", "HostedRows", "InlineStickerLayer", "InputDataUI", "InputTextView", "InstantPageRendering", "LocalAnimations",
            "TelegramContext", "TelegramTheme", "TelegramUtils", "UniqueGiftBackground", .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"), .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer"), .product(name: "InputView", package: "InputView"),
        ]),
    ]
)
} else {
package = Package(
    name: "ChatDrawnRows",
    products: [.library(name: "ChatDrawnRules", targets: ["ChatDrawnRules"])],
    dependencies: [platformServices],
    targets: drawnTargets
)
}
