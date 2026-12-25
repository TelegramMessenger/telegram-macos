// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false

let rules: [Target] = [
    .target(name: "ModerationRules"),
    .testTarget(name: "ModerationRulesTests", dependencies: ["ModerationRules"]),
]
let rulesProduct: Product = .library(name: "ModerationRules", targets: ["ModerationRules"])

let package: Package
if portableOnly && !hasEngine {
package = Package(name: "PeerModerationUI", products: [rulesProduct], targets: rules)
} else {
let chatPackages: [Package.Dependency] = portableOnly ? [] : [.package(name: "ChatUI", path: "../ChatUI")]
let chatTests: [Target.Dependency] = portableOnly ? [] : [.product(name: "ChatUI", package: "ChatUI")]
let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("HostedRows", "../HostedRows"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("AppAnalytics", "../AppAnalytics"),
]

package = Package(
    name: "PeerModerationUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PeerModerationUI", targets: ["PeerModerationUI"]),
        rulesProduct,
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + chatPackages + deps.map { .package(name: $0.0, path: $0.1) },
    targets: rules + [
        .target(
            name: "PeerModerationUI",
            dependencies: [
                .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
                "ModerationRules",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices")
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PeerModerationUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "PeerModerationUITests",
            dependencies: [
                "PeerModerationUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
            ] + chatTests,
            path: "Tests/PeerModerationUITests",
            exclude: portableOnly ? ["ChannelParticipantAvatarMenuTests.swift"] : []),
    ]
)
}
