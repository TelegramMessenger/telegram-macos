// swift-tools-version:5.9

import PackageDescription

let windowsStack: LinkerSetting = .unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))

let package = Package(
    name: "InputDataUI",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "InputDataUI", targets: ["InputDataUI"])],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"), .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ],
    targets: [
        .target(name: "InputDataUI", dependencies: [
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
            .product(name: "AppAnalytics", package: "AppAnalytics"),
            .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomNavigation", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "PlatformMac", package: "PlatformMac", condition: .when(platforms: [.macOS])),
            .product(name: "LoomAppKit", package: "LoomAppKit", condition: .when(platforms: [.macOS])),
        ], exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "InputDataUITests", dependencies: [.product(name: "LoomApp", package: "Loom"), .product(name: "PlatformMac", package: "PlatformMac"),
            "InputDataUI", .product(name: "AccountTestSupport", package: "TelegramContext"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomTools", package: "Loom"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "TelegramUtils", package: "TelegramUtils"), .product(name: "UITestSupport", package: "TelegramUtils"), .product(name: "ThemeTestSupport", package: "TelegramTheme"),
            .product(name: "LoomTelegram", package: "LoomTelegram"), .product(name: "LoomAppKit", package: "LoomAppKit"),
        ], linkerSettings: [windowsStack])
    ]
)

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
if portableOnly {
    let native = ["PlatformMac", "LoomAppKit"]
    package.dependencies.removeAll { native.contains($0.name ?? "") }
    for target in package.targets {
        target.dependencies = target.dependencies.filter {
            if case let .productItem(name, _, _, _) = $0 { return !native.contains(name) }
            return true
        } + [.product(name: "LoomSignalBridge", package: "SharedCore")]
    }
    package.targets[1].exclude = ["LoomEmbeddedCheckoutTests.swift", "LoomTooltipTests.swift"]
}
