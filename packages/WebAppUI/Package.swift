// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if portableOnly && Context.environment["TELEGRAM_ENGINE"]?.isEmpty != false {
package = Package(
    name: "WebAppUI",
    products: [
        .library(name: "BrowserFind", targets: ["BrowserFind"]),
    ],
    dependencies: [.package(path: "../PlatformServices"), .package(path: "../Strings"), .package(path: "../TelegramRust")],
    targets: [
        .target(name: "WebAppUI", dependencies: [.product(name: "LoomApp", package: "Loom"), "PlatformServices", "Strings"], path: "Sources/WebAppUI/Portable"),
        .testTarget(name: "BrowserShortcutTests", dependencies: ["WebAppUI", "PlatformServices"], path: "Tests/WebAppUITests/Portable"),
        .target(name: "BrowserFind", path: "BrowserFind"),
        .target(name: "MiniAppSecurity", dependencies: ["PlatformServices", "TelegramRust"]),
        .testTarget(name: "MiniAppSecurityTests", dependencies: ["MiniAppSecurity", "PlatformServices"]),
        .testTarget(name: "BrowserFindTests", dependencies: ["BrowserFind"], path: "Tests/BrowserFindTests"),
    ]
)
} else {
package = Package(
    name: "WebAppUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "WebAppUI", targets: ["WebAppUI"]),
    ] + (portableOnly ? [.library(name: "BrowserFind", targets: ["BrowserFind"])] : []),
    dependencies: [
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "FeatureNavigation", path: "../FeatureNavigation"), .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "HiddenChats", path: "../HiddenChats"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"), .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LocalAnimations", path: "../LocalAnimations"), .package(name: "LottiePlayer", path: "../LottiePlayer"), .package(name: "DocumentXPC", path: "../DocumentXPC"),
        .package(name: "LockdownMode", path: "../LockdownMode"),
        .package(name: "TelegramLinks", path: "../TelegramLinks"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"), .package(name: "TelegramRust", path: "../TelegramRust"),
    ] + (portableOnly ? [] : [.package(name: "LoomAppKit", path: "../LoomAppKit")]),
    targets: [
        .target(name: "BrowserFind", path: "BrowserFind"),
        .target(name: "MiniAppSecurity", dependencies: ["PlatformServices", "TelegramRust"]),
        .testTarget(name: "MiniAppSecurityTests", dependencies: ["MiniAppSecurity", "PlatformServices"]),
        .target(name: "WebAppState", dependencies: ["MiniAppSecurity", "PlatformServices", .product(name: "MessageTypes", package: "ChatModeTypes"), .product(name: "LoomApp", package: "Loom"), .product(name: "SharedCore", package: "SharedCore")]),
        .testTarget(name: "WebAppStateTests", dependencies: ["WebAppState", .product(name: "AccountTestSupport", package: "TelegramContext"), "MiniAppSecurity", "PlatformServices", .product(name: "LoomApp", package: "Loom"), .product(name: "SharedCore", package: "SharedCore")]),
        .target(
            name: "WebAppUI",
            dependencies: [
                .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"), .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"), .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                "BrowserFind",
                "MiniAppSecurity",
                "WebAppState",
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer"),
                .product(name: "FeatureNavigation", package: "FeatureNavigation"), .product(name: "ChatModeTypes", package: "ChatModeTypes"), .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
                .product(name: "HiddenChats", package: "HiddenChats"),
                .product(name: "LoomApp", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LocalAnimations", package: "LocalAnimations"), .product(name: "LottiePlayer", package: "LottiePlayer"), .product(name: "DocumentXPC", package: "DocumentXPC"),
                .product(name: "LockdownMode", package: "LockdownMode", condition: nil),
                .product(name: "LockdownDialogs", package: "LockdownMode"),
                .product(name: "TelegramLinks", package: "TelegramLinks"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil), .product(name: "PlatformServices", package: "PlatformServices"),
            ] + (portableOnly ? [.product(name: "LoomSignalBridge", package: "SharedCore")] : []),
            path: "Sources/WebAppUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "WebAppUITests",
            dependencies: [
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                .product(name: "HiddenChats", package: "HiddenChats"),
                .product(name: "AccountTestSupport", package: "TelegramContext"), .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"), .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                "WebAppUI",
                "MiniAppSecurity",
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "UITestSupport", package: "TelegramUtils"),
                .product(name: "LoomApp", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ] + [portableOnly ? .product(name: "LoomSignalBridge", package: "SharedCore") : .product(name: "LoomAppKit", package: "LoomAppKit")],
            path: "Tests/WebAppUITests"),
        .testTarget(name: "BrowserFindTests", dependencies: ["BrowserFind"], path: "Tests/BrowserFindTests"),
    ]
)
}
