// swift-tools-version:5.9

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if portableOnly {
    package = Package(
        name: "PeerModerationUI",
        products: [.library(name: "ModerationRules", targets: ["ModerationRules"])],
        targets: [
            .target(name: "ModerationRules"),
            .testTarget(name: "ModerationRulesTests", dependencies: ["ModerationRules"]),
        ]
    )
} else {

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
        .library(name: "ModerationRules", targets: ["ModerationRules"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "ChatUI", path: "../ChatUI"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(name: "ModerationRules"),
        .testTarget(name: "ModerationRulesTests", dependencies: ["ModerationRules"]),
        .target(
            name: "PeerModerationUI",
            dependencies: [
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
                .product(name: "ChatUI", package: "ChatUI"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Tests/PeerModerationUITests"),
    ]
)
}
