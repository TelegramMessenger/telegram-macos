// swift-tools-version:5.9

import PackageDescription

let platformServices: Package.Dependency = .package(name: "PlatformServices", path: "../PlatformServices")
let loom: Package.Dependency = .package(name: "Loom", path: "../Loom")
let textLayout: [Target.Dependency] = [
    .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
]
let drawnTargets: [Target] = [
    .target(name: "RichMessageLayout", dependencies: textLayout),
    .testTarget(name: "RichMessageLayoutTests", dependencies: ["RichMessageLayout"] + textLayout),
    .target(name: "BubbleText", dependencies: textLayout),
    .testTarget(name: "BubbleTextTests", dependencies: ["BubbleText"] + textLayout),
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
if !portableOnly || Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false {
package = Package(
    name: "ChatDrawnRows", platforms: [.macOS(.v10_13)], products: [
        .library(name: "ChatDrawnRows", targets: ["ChatDrawnRows"]),
        .library(name: "ChatDrawnRules", targets: ["ChatDrawnRules"]),
    ],
    dependencies: [
        loom,
        .package(path: "../LoomTelegram"), .package(path: "../SharedCore"), .package(path: "../ChatCore"), .package(path: "../TelegramHelpers"),
        .package(path: "../TelegramMedia"), .package(path: "../OnDeviceSpeech"), .package(path: "../ChatHistoryModel"), .package(path: "../ChatModeTypes"),
        .package(path: "../DocumentXPC"), .package(path: "../FeatureNavigation"), .package(path: "../HostedRows"), .package(path: "../InlineStickerLayer"), .package(path: "../InputDataUI"),
        .package(path: "../InputTextView"), .package(path: "../InstantPageRendering"), .package(path: "../LocalAnimations"),
        .package(path: "../TelegramContext"), .package(path: "../TelegramTheme"), .package(path: "../TelegramUtils"),
        .package(path: "../UniqueGiftBackground"),
        .package(name: "InputView", path: "../InputView"), platformServices,
    ],
    targets: drawnTargets + [
        .target(name: "ChatDrawnRows", dependencies: [
            "BubbleText", "ChatDrawnRules", "LinkProgressHit", "RichMessageLayout", "LoomTelegram", "SharedCore", "ChatCore", "TelegramHelpers", "TelegramMedia", "OnDeviceSpeech", "ChatHistoryModel", "ChatModeTypes",
            "DocumentXPC", "FeatureNavigation", "HostedRows", "InlineStickerLayer", "InputDataUI", "InputTextView", "InstantPageRendering", "LocalAnimations",
            "TelegramContext", "TelegramTheme", "TelegramUtils", "UniqueGiftBackground", .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"),
        ]),
    ]
)
} else {
package = Package(
    name: "ChatDrawnRows",
    products: [.library(name: "ChatDrawnRules", targets: ["ChatDrawnRules"])],
    dependencies: [loom, platformServices],
    targets: drawnTargets
)
}
