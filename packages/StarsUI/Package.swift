// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false

let starsRules: [Target] = [
    .target(name: "StarsRules", dependencies: ["SharedCore", .product(name: "LoomCore", package: "Loom")]),
    .testTarget(name: "StarsRulesTests", dependencies: ["StarsRules", "SharedCore", .product(name: "LoomCore", package: "Loom")]),
]

let package: Package
if portableOnly && !hasEngine {
package = Package(
    name: "StarsUI",
    dependencies: [.package(name: "Loom", path: "../Loom"), .package(name: "SharedCore", path: "../SharedCore")],
    targets: starsRules
)
} else {
let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("UniqueGiftBackground", "../UniqueGiftBackground"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("HiddenChats", "../HiddenChats"),
    ("TelegramMedia", "../TelegramMedia"),
    ("SceneEffects", "../SceneEffects"),
    ("TelegramHelpers", "../TelegramHelpers"),
    ("AppAnalytics", "../AppAnalytics"),
    ("LockdownMode", "../LockdownMode"),
    ("LoomTelegramAPI", "../LoomTelegramAPI"),
    ("TelegramLinks", "../TelegramLinks"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
]

package = Package(
    name: "StarsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "StarsUI", targets: ["StarsUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "InputView", path: "../InputView"), .package(name: "PlatformIsolation", path: "../PlatformIsolation"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: starsRules + [
        .target(
            name: "StarsUI",
            dependencies: [
                .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"), .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
                "StarsRules",
                .product(name: "LockdownDialogs", package: "LockdownMode"),
                .product(name: "LoomAssetClient", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "ChatInputText", package: "InputView"), .product(name: "PlatformServices", package: "PlatformServices"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/StarsUI",
            exclude: ["Loom"], resources: [.copy("Resources/GiftCraftSounds")], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "StarsUITests",
            dependencies: [
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                "StarsUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "TelegramMedia", package: "TelegramMedia"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "PlatformStandIns", package: "PlatformIsolation"),
            ],
            path: "Tests/StarsUITests",
            exclude: portableOnly ? ["PaymentsUI/CardTokenRedirectTests.swift", "PaymentsUI/PaymentWebKitTests.swift",
                                     "StarGiftOriginalDetailsFooterTests.swift"] : []),
    ]
)
}
