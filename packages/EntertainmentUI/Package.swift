// swift-tools-version:5.9

import PackageDescription

let pickerTargets: [Target] = [
    .target(name: "PickerHitTest"), .testTarget(name: "PickerHitTestTests", dependencies: ["PickerHitTest"]),
    .target(name: "GifPickerState"), .testTarget(name: "GifPickerStateTests", dependencies: ["GifPickerState"]),
    .target(name: "PickerLifecycle", dependencies: [.product(name: "LoomApp", package: "Loom")]),
    .testTarget(name: "PickerLifecycleTests", dependencies: ["PickerLifecycle", .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomCore", package: "Loom")],
                linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false

let package: Package
if !portableOnly || hasEngine {
package = Package(
    name: "EntertainmentUI",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "EntertainmentUI", targets: ["EntertainmentUI"])],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(path: "../EmojiCatalog"), .package(path: "../Loom"), .package(path: "../LoomTelegram"), .package(path: "../LoomTelegramAPI"),
        .package(path: "../AppAnalytics"), .package(path: "../SharedCore"), .package(path: "../TelegramTheme"),
        .package(path: "../TelegramContext"), .package(path: "../TelegramUtils"), .package(path: "../LottiePlayer"),
        .package(path: "../TelegramMedia"), .package(path: "../InlineStickerLayer"), .package(path: "../InputDataUI"),
        .package(path: "../FeatureNavigation"), .package(path: "../ChatModeTypes"), .package(path: "../TelegramHelpers"),
        .package(name: "InputView", path: "../InputView"),
    ] + (portableOnly ? [] : [.package(name: "LoomAppKit", path: "../LoomAppKit")]),
    targets: pickerTargets + [
        .target(name: "EntertainmentUI", dependencies: [
            .product(name: "EmojiCatalog", package: "EmojiCatalog"), "GifPickerState", "PickerHitTest", "PickerLifecycle", "LoomTelegram", "LoomTelegramAPI", "AppAnalytics", "SharedCore", "TelegramTheme",
            "TelegramContext", "TelegramUtils", "LottiePlayer", "TelegramMedia", "InlineStickerLayer", "InputDataUI",
            "FeatureNavigation", "ChatModeTypes", "TelegramHelpers", .product(name: "ChatPermissions", package: "ChatModeTypes"),
            .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "PlatformServices", package: "PlatformServices"),
        ], exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "EntertainmentUITests", dependencies: [
            "EntertainmentUI", .product(name: "EmojiCatalog", package: "EmojiCatalog"), "SharedCore", "TelegramContext", "TelegramHelpers", "TelegramUtils", "AppAnalytics", "ChatModeTypes", "TelegramMedia",
            .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
        ] + (portableOnly ? [] : [.product(name: "LoomAppKit", package: "LoomAppKit")]),
                    exclude: portableOnly ? ["EntertainmentHostedPageViewMacTests.swift", "ReactionsWindowContentViewTests.swift"] : []),
    ]
)
} else {
package = Package(name: "EntertainmentUI", dependencies: [.package(path: "../Loom")], targets: pickerTargets)
}
