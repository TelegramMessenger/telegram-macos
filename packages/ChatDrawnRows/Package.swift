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
    name: "ChatDrawnRows", platforms: [.macOS(.v10_13)], products: [.library(name: "ChatDrawnRows", targets: ["ChatDrawnRows"])],
    dependencies: [
        .package(path: "../Loom"), .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(path: "../LoomTelegram"), .package(path: "../SharedCore"), .package(path: "../ChatCore"), .package(path: "../TelegramHelpers"),
        .package(path: "../TelegramMedia"), .package(path: "../ChatHistoryModel"), .package(path: "../ChatModeTypes"),
        .package(path: "../DocumentXPC"), .package(path: "../HostedRows"), .package(path: "../InlineStickerLayer"), .package(path: "../InputDataUI"),
        .package(path: "../InputTextView"), .package(path: "../InstantPageRendering"), .package(path: "../LocalAnimations"),
        .package(path: "../TelegramContext"), .package(path: "../TelegramTheme"), .package(path: "../TelegramUtils"),
        .package(path: "../UniqueGiftBackground"),
        .package(name: "InputView", path: "../InputView"), .package(path: "../PlatformServices"),
    ],
    targets: [
        .target(name: "LinkProgressHit", dependencies: ["PlatformServices"]), .testTarget(name: "LinkProgressHitTests", dependencies: ["LinkProgressHit"]),
        .testTarget(name: "ChatDrawnRowsTests", dependencies: ["ChatDrawnRows"]),
        .target(name: "ChatDrawnRows", dependencies: [
            "LinkProgressHit", "LoomTelegram", "SharedCore", "ChatCore", "TelegramHelpers", "TelegramMedia", "ChatHistoryModel", "ChatModeTypes",
            "DocumentXPC", "HostedRows", "InlineStickerLayer", "InputDataUI", "InputTextView", "InstantPageRendering", "LocalAnimations",
            "TelegramContext", "TelegramTheme", "TelegramUtils", "UniqueGiftBackground", .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"), .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer"), .product(name: "InputView", package: "InputView"),
        ]),
    ]
)
} else {
package = Package(name: "ChatDrawnRows", dependencies: [.package(path: "../PlatformServices")], targets: [
    .target(name: "ChatDrawnRows", path: "Sources/ChatDrawnRows/Portable"),
    .testTarget(name: "ChatDrawnRowsTests", dependencies: ["ChatDrawnRows"]),
    .target(name: "LinkProgressHit", dependencies: ["PlatformServices"]), .testTarget(name: "LinkProgressHitTests", dependencies: ["LinkProgressHit"]),
])
}
