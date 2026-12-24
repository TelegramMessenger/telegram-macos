// swift-tools-version:5.9

import PackageDescription

let dependencies: [Target.Dependency] = [
    .product(name: "SharedCore", package: "SharedCore"),
]
let inflate: Target.Dependency = .product(name: "BoundedInflateNative", package: "BoundedInflate")
let loomNavigation: Target.Dependency = .product(name: "LoomNavigation", package: "Loom")

let package = Package(
    name: "TelegramTheme",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ThemeInk", targets: ["ThemeInk"]),
        .library(name: "TelegramTheme", targets: ["TelegramTheme"]),
        .library(name: "TelegramThemeShare", targets: ["TelegramThemeShare"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(path: "../ApiCredentials"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ],
    targets: [
        .target(
            name: "ThemeInk",
            dependencies: [.product(name: "LoomCoreShared", package: "Loom"), .product(name: "LoomUI", package: "Loom")],
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .target(
            name: "TelegramTheme",
            dependencies: dependencies + ["ThemeInk", inflate, loomNavigation, .product(name: "LoomCoreShared", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "ApiCredentials", package: "ApiCredentials")],
            path: "Sources/TelegramTheme",
            exclude: ["ResourcesQueue.swift", "Icons"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .target(
            name: "TelegramThemeShare",
            dependencies: dependencies + ["ThemeInk", inflate, loomNavigation, .product(name: "LoomCoreShared", package: "Loom"), .product(name: "LoomUI", package: "Loom")],
            path: "Sources/TelegramThemeShare",
            exclude: ["ResourcesQueue.swift"],
            swiftSettings: [.define("SHARE")]),
        .testTarget(name: "TelegramThemeTests", dependencies: ["TelegramTheme", .product(name: "LoomCoreShared", package: "Loom"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "LoomAppKit", package: "LoomAppKit")] + dependencies),
        .testTarget(
            name: "TelegramThemeShareTests",
            dependencies: ["TelegramThemeShare", loomNavigation, .product(name: "LoomCoreShared", package: "Loom"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "LoomAppKit", package: "LoomAppKit")] + dependencies,
            path: "Tests/TelegramThemeShareTests"),
    ]
)
