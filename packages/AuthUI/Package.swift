// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let nativeTests: [String] = []
#else
let nativeTests = ["AuthSecretFieldTests.swift"]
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
        .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
        .package(name: "FeatureNavigation", path: "../FeatureNavigation"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "TelegramHelpers", path: "../TelegramHelpers"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
    ],
    targets: [
        .target(
            name: "AuthUI",
            dependencies: [
                .product(name: "ApiCredentials", package: "ApiCredentials"),
                .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LottiePlayer", package: "LottiePlayer", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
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
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Tests/AuthUITests",
            exclude: nativeTests),
    ]
)
