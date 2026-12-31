// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let systemPackages: [Package.Dependency] = [portableOnly ? .package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC") : .package(name: "PlatformMac", path: "../PlatformMac")]
let images: [Target.Dependency] = portableOnly ? [.product(name: "ImageDecodeXPC", package: "ImageDecodeXPC")] : []
let nativeTests: [Target.Dependency] = [.product(name: "LoomApp", package: "Loom"), .product(name: "LoomCompiler", package: "Loom")] + (portableOnly ? [] : [.product(name: "PlatformMac", package: "PlatformMac")])
let nativeThemeTests = ["SkinIconsMacTests.swift"]
let nativeShareTests = ["ShareThemeConstructionMacTests.swift", "ThemeImageDrawingMacTests.swift"]

let sharedCore: Target.Dependency = .product(name: "SharedCore", package: "SharedCore")
let loomCore: Target.Dependency = .product(name: "LoomCoreShared", package: "Loom")
let loomUI: Target.Dependency = .product(name: "LoomUI", package: "Loom")
let loomNavigation: Target.Dependency = .product(name: "LoomNavigation", package: "Loom")
let platformServices: Target.Dependency = .product(name: "PlatformServices", package: "PlatformServices")
let dependencies = [sharedCore, .product(name: "LoomApp", package: "Loom"), loomCore, loomUI, loomNavigation, platformServices, "ThemeInk"] + images

let package = Package(
    name: "TelegramTheme",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ThemeInk", targets: ["ThemeInk"]),
        .library(name: "TelegramTheme", targets: ["TelegramTheme"]),
        .library(name: "TelegramThemeShare", targets: ["TelegramThemeShare"]),
        .library(name: "ThemeTestSupport", targets: ["ThemeTestSupport"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(path: "../ApiCredentials"),
    ] + systemPackages,
    targets: [
        .target(
            name: "ThemeInk",
            dependencies: [.product(name: "LoomApp", package: "Loom"), loomCore, loomUI],
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .target(
            name: "TelegramTheme",
            dependencies: dependencies + [.product(name: "ApiCredentials", package: "ApiCredentials")],
            path: "Sources/TelegramTheme",
            exclude: ["ResourcesQueue.swift", "Icons"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .target(
            name: "TelegramThemeShare",
            dependencies: dependencies,
            path: "Sources/TelegramThemeShare",
            exclude: ["ResourcesQueue.swift"],
            swiftSettings: [.define("SHARE")]),
        .target(name: "ThemeTestSupport", dependencies: [loomUI, platformServices] + (portableOnly ? [loomCore] : [.product(name: "PlatformMac", package: "PlatformMac")]), path: "Tests/ThemeTestSupport", exclude: portableOnly ? [] : ["BlankInkBackend.swift"]),
        .testTarget(name: "TelegramThemeTests", dependencies: ["TelegramTheme"] + [sharedCore, loomCore, loomUI] + nativeTests + (portableOnly ? ["ThemeInk"] : []),
                    exclude: portableOnly ? nativeThemeTests : []),
        .testTarget(name: "TelegramThemeShareTests", dependencies: ["TelegramThemeShare", "ThemeTestSupport", sharedCore, loomCore, loomUI, loomNavigation] + nativeTests,
                    exclude: portableOnly ? nativeShareTests : []),
    ]
)
