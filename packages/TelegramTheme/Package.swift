// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let nativePackages: [Package.Dependency] = portableOnly ? [] : [.package(name: "LoomAppKit", path: "../LoomAppKit")]
let nativeTests: [Target.Dependency] = portableOnly ? [] : [.product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "LoomCompiler", package: "Loom")]
let nativeThemeTests = ["AvatarBackdropTests.swift", "ChatPresentationTests.swift", "MediaArtworkTests.swift", "MessageBubbleMaskTests.swift", "PlatformImageDefaultTests.swift", "SkinIconsTests.swift", "ThemeTextBadgeTests.swift", "ThemeThumbnailTests.swift"]
let nativeShareTests = ["MediaCacheTests.swift", "MessageBubbleGeometryTests.swift", "ShareThemeAssets.swift", "ShareThemeConstructionTests.swift", "ThemeImageDrawingTests.swift"]

let sharedCore: Target.Dependency = .product(name: "SharedCore", package: "SharedCore")
let loomCore: Target.Dependency = .product(name: "LoomCoreShared", package: "Loom")
let loomGeometry: Target.Dependency = .product(name: "LoomGeometry", package: "Loom")
let loomNavigation: Target.Dependency = .product(name: "LoomNavigation", package: "Loom")
let loomUI: Target.Dependency = .product(name: "LoomUI", package: "Loom")
let dependencies: [Target.Dependency] = [
    sharedCore, loomCore, loomGeometry, loomNavigation, loomUI,
    .product(name: "PlatformServices", package: "PlatformServices"),
    .product(name: "BoundedInflateNative", package: "BoundedInflate"),
]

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
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(path: "../ApiCredentials"),
    ] + nativePackages,
    targets: [
        .target(
            name: "ThemeInk",
            dependencies: [loomCore, loomUI],
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .target(
            name: "TelegramTheme",
            dependencies: dependencies + ["ThemeInk", .product(name: "ApiCredentials", package: "ApiCredentials")],
            path: "Sources/TelegramTheme",
            exclude: ["ResourcesQueue.swift", "Icons"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .target(
            name: "TelegramThemeShare",
            dependencies: dependencies + ["ThemeInk"],
            path: "Sources/TelegramThemeShare",
            exclude: ["ResourcesQueue.swift"],
            swiftSettings: [.define("SHARE")]),
        .testTarget(name: "TelegramThemeTests", dependencies: ["TelegramTheme", sharedCore, loomCore, loomGeometry, loomUI] + (portableOnly ? ["ThemeInk"] : nativeTests), exclude: portableOnly ? nativeThemeTests : []),
        .testTarget(name: "TelegramThemeShareTests", dependencies: ["TelegramThemeShare", sharedCore, loomCore, loomNavigation, loomUI] + nativeTests, exclude: portableOnly ? nativeShareTests : []),
    ]
)
