// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let nativeTests: [String] = []
let otherTests: [Target.Dependency] = []
#else
let nativeTests = ["AuthSecretFieldTests.swift"]
#if os(Linux)
let otherTests: [Target.Dependency] = [.product(name: "AccountTestSupport", package: "TelegramContext")] + ["PlatformLinux", "SecurityKeyFixtures"].map { .product(name: $0, package: "PlatformServices") }
#else
let otherTests: [Target.Dependency] = [.product(name: "AccountTestSupport", package: "TelegramContext"), .product(name: "PlatformWindows", package: "PlatformServices")]
#endif
#endif

let package = Package(
    name: "AuthUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AuthUI", targets: ["AuthUI"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "ApiCredentials", path: "../ApiCredentials"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(name: "FeatureNavigation", path: "../FeatureNavigation"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "TelegramHelpers", path: "../TelegramHelpers"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
    ],
    targets: [
        .target(
            name: "AuthUI",
            dependencies: [
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "ApiCredentials", package: "ApiCredentials"),
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LottiePlayer", package: "LottiePlayer", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "TelegramHelpers", package: "TelegramHelpers"),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/AuthUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "AuthUITests",
            dependencies: [
                "AuthUI",
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomApp", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ] + otherTests,
            path: "Tests/AuthUITests",
            exclude: nativeTests),
    ]
)
