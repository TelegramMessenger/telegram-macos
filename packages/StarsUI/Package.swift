// swift-tools-version:5.9

import PackageDescription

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
    ("TelegramMedia", "../TelegramMedia"),
    ("SceneEffects", "../SceneEffects"),
    ("TelegramHelpers", "../TelegramHelpers"),
    ("InputTextView", "../InputTextView"),
    ("AppAnalytics", "../AppAnalytics"),
    ("LockdownMode", "../LockdownMode"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
]

let starsRules: [Target] = [
    .target(name: "StarsRules", dependencies: ["SharedCore", .product(name: "LoomCore", package: "Loom")]),
    .testTarget(name: "StarsRulesTests", dependencies: ["StarsRules", "SharedCore", .product(name: "LoomCore", package: "Loom")]),
]

let package = Package(
    name: "StarsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "StarsUI", targets: ["StarsUI"]),
    ],
    dependencies: [
        .package(name: "Stripe", path: "../../submodules/Stripe"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "InputView", path: "../InputView"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "UniqueGiftRenderer", path: "../UniqueGiftRenderer"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: starsRules + [
        .target(
            name: "StarsUI",
            dependencies: [
                "StarsRules",
                .product(name: "LockdownDialogs", package: "LockdownMode"),
                .product(name: "Stripe", package: "Stripe"),
                .product(name: "LoomAssetClient", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "LoomAppKit", package: "LoomAppKit"),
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
                .product(name: "UniqueGiftRenderer", package: "UniqueGiftRenderer"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ],
            path: "Tests/StarsUITests"),
    ]
)

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

if portableOnly {
package.platforms = nil
package.products = []
package.dependencies = [.package(name: "Loom", path: "../Loom"), .package(name: "SharedCore", path: "../SharedCore")]
package.targets = starsRules
}
