// swift-tools-version:5.9

import PackageDescription

let pickerTargets: [Target] = [
    .target(name: "PickerHitTest"), .testTarget(name: "PickerHitTestTests", dependencies: ["PickerHitTest"]),
    .target(name: "GifPickerState"), .testTarget(name: "GifPickerStateTests", dependencies: ["GifPickerState"]),
    .target(name: "PickerLifecycle", dependencies: [.product(name: "LoomCore", package: "Loom")]),
    .testTarget(name: "PickerLifecycleTests", dependencies: ["PickerLifecycle", .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomCore", package: "Loom")],
                linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if !portableOnly {
package = Package(
    name: "EntertainmentUI",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "EntertainmentUI", targets: ["EntertainmentUI"])],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(path: "../Loom"), .package(path: "../LoomTelegram"), .package(path: "../LoomTelegramAPI"),
        .package(path: "../AppAnalytics"), .package(path: "../SharedCore"), .package(path: "../TelegramTheme"),
        .package(path: "../TelegramContext"), .package(path: "../TelegramUtils"), .package(path: "../LottiePlayer"),
        .package(path: "../TelegramMedia"), .package(path: "../InlineStickerLayer"), .package(path: "../InputDataUI"),
        .package(path: "../FeatureNavigation"), .package(path: "../ChatModeTypes"),
        .package(name: "InputView", path: "../InputView"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ],
    targets: pickerTargets + [
        .target(name: "EmojiCatalog", dependencies: ["SharedCore", .product(name: "LoomCore", package: "Loom")]),
        .testTarget(name: "EmojiCatalogTests", dependencies: ["EmojiCatalog", "SharedCore", .product(name: "LoomCore", package: "Loom")]),
        .target(name: "EntertainmentUI", dependencies: [
            "EmojiCatalog", "GifPickerState", "PickerHitTest", "PickerLifecycle", "LoomTelegram", "LoomTelegramAPI", "AppAnalytics", "SharedCore", "TelegramTheme",
            "TelegramContext", "TelegramUtils", "LottiePlayer", "TelegramMedia", "InlineStickerLayer", "InputDataUI",
            "FeatureNavigation", "ChatModeTypes", .product(name: "ChatPermissions", package: "ChatModeTypes"),
            .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "PlatformServices", package: "PlatformServices"),
        ], exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "EntertainmentUITests", dependencies: [
            "EntertainmentUI", "SharedCore", "TelegramContext", "TelegramUtils", "AppAnalytics", "ChatModeTypes", .product(name: "LoomAppKit", package: "LoomAppKit"),
        ]),
    ]
)
} else {
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let engineModules: [Target.Dependency] = [.product(name: "LoomCore", package: "Loom")] + ["Postbox", "TelegramCore"].map { .product(name: $0, package: "TelegramEngine") }
package = Package(
    name: "EntertainmentUI",
    dependencies: [.package(path: "../Loom")] + (engine.isEmpty ? [] : [.package(name: "TelegramEngine", path: engine)]),
    targets: pickerTargets + (engine.isEmpty ? [] : [
        .target(name: "EmojiCatalog", dependencies: engineModules),
        .testTarget(name: "EmojiCatalogTests", dependencies: ["EmojiCatalog"] + engineModules),
    ])
)
}
