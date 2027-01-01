// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portable = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portable = true
#endif

let package = Package(
    name: "FeatureNavigation",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "FeatureNavigation", targets: ["FeatureNavigation"])],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"), .package(name: "SceneEffects", path: "../SceneEffects"), .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(name: "Loom", path: "../Loom"), .package(name: "PlatformServices", path: "../PlatformServices"),
    ] + (portable ? [.package(name: "LoomDesktop", path: "../Loom/Devkit/desktop")] : []),
    targets: [
        .target(name: "FeatureNavigation", dependencies: [
            .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
            .product(name: "AppAnalytics", package: "AppAnalytics"), .product(name: "SceneEffects", package: "SceneEffects"), .product(name: "LottiePlayer", package: "LottiePlayer"),
            .product(name: "LoomApp", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
        ], exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "FeatureNavigationTests", dependencies: [
            "FeatureNavigation",
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "AppAnalytics", package: "AppAnalytics"),
            .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "AccountTestSupport", package: "TelegramContext"),
            .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
        ] + (portable ? [.product(name: "LoomDesktopHost", package: "LoomDesktop"), .product(name: "LoomRenderer", package: "Loom")] : []),
        swiftSettings: portable ? [.define("DRAWS_PICTURES")] : [])
    ]
)
