// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if portableOnly {
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let engineModules: [Target.Dependency] = ["Postbox", "SwiftSignalKit", "TelegramCore"].map { .product(name: $0, package: "TelegramEngine") }
let enginePackages: [Package.Dependency] = [
    .package(name: "TelegramEngine", path: engine), .package(path: "../FoundationUtils"), .package(path: "../InAppSettings"), .package(path: "../Loom"),
]
let engineTargets: [Target] = [
    .target(name: "WebAppState", dependencies: [
        "MiniAppSecurity", "PlatformServices", "FoundationUtils", "InAppSettings",
        .product(name: "IdentifiedEquatable", package: "Strings"), .product(name: "LoomCore", package: "Loom"),
    ] + engineModules),
    .testTarget(name: "WebAppStateTests", dependencies: ["WebAppState", "MiniAppSecurity", "PlatformServices", "InAppSettings", .product(name: "LoomCore", package: "Loom")] + engineModules),
]
package = Package(
    name: "WebAppUI",
    products: [
        .library(name: "BrowserFind", targets: ["BrowserFind"]),
    ],
    dependencies: [.package(path: "../PlatformServices"), .package(path: "../Strings")] + (engine.isEmpty ? [] : enginePackages),
    targets: [
        .target(name: "WebAppUI", dependencies: ["PlatformServices", "Strings"], path: "Sources/WebAppUI/Portable"),
        .testTarget(name: "BrowserShortcutTests", dependencies: ["WebAppUI", "PlatformServices"], path: "Tests/WebAppUITests/Portable"),
        .target(name: "BrowserFind", path: "BrowserFind"),
        .target(name: "MiniAppSecurity", dependencies: ["PlatformServices"]),
        .testTarget(name: "MiniAppSecurityTests", dependencies: ["MiniAppSecurity", "PlatformServices"]),
        .testTarget(name: "BrowserFindTests", dependencies: ["BrowserFind"], path: "Tests/BrowserFindTests"),
    ] + (engine.isEmpty ? [] : engineTargets)
)
} else {
let deps: [String: String] = [:]

package = Package(
    name: "WebAppUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "WebAppUI", targets: ["WebAppUI"]),
    ],
    dependencies: [
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "FeatureNavigation", path: "../FeatureNavigation"), .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LockdownMode", path: "../LockdownMode"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"), .package(name: "LoomAppKit", path: "../LoomAppKit"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
    ],
    targets: [
        .target(name: "BrowserFind", path: "BrowserFind"),
        .target(name: "MiniAppSecurity", dependencies: ["PlatformServices"]),
        .testTarget(name: "MiniAppSecurityTests", dependencies: ["MiniAppSecurity", "PlatformServices"]),
        .target(name: "WebAppState", dependencies: ["MiniAppSecurity", "PlatformServices", .product(name: "LoomCore", package: "Loom"), .product(name: "SharedCore", package: "SharedCore")]),
        .testTarget(name: "WebAppStateTests", dependencies: ["WebAppState", "MiniAppSecurity", "PlatformServices", .product(name: "LoomCore", package: "Loom"), .product(name: "SharedCore", package: "SharedCore")]),
        .target(
            name: "WebAppUI",
            dependencies: [
                .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
                "BrowserFind",
                "MiniAppSecurity",
                "WebAppState",
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer"),
                .product(name: "FeatureNavigation", package: "FeatureNavigation"), .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LockdownMode", package: "LockdownMode", condition: nil),
                .product(name: "LockdownDialogs", package: "LockdownMode"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil), .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/WebAppUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "WebAppUITests",
            dependencies: [
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                "WebAppUI",
                "MiniAppSecurity",
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "LoomCore", package: "Loom"), .product(name: "LoomAppKit", package: "LoomAppKit"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ],
            path: "Tests/WebAppUITests"),
        .testTarget(name: "BrowserFindTests", dependencies: ["BrowserFind"], path: "Tests/BrowserFindTests"),
    ]
)
}
