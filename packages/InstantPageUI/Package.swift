// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let hasPages = !portableOnly || !engine.isEmpty

let values: [Target.Dependency] = [
    .product(name: "InstantPageCore", package: "InstantPageRendering"),
    .product(name: "LockdownMode", package: "LockdownMode"),
    .product(name: "LoomCore", package: "Loom"),
] + (portableOnly ? [
    .product(name: "Postbox", package: "TelegramEngine"),
    .product(name: "TelegramCore", package: "TelegramEngine"),
    .product(name: "TelegramMediaResources", package: "TelegramMediaResources"),
] : [.product(name: "SharedCore", package: "SharedCore")])
let document: [Target] = portableOnly && engine.isEmpty ? [] : [
    .target(name: "InstantPageDocument", dependencies: values + [.product(name: "MessageTypes", package: "ChatModeTypes")]),
    .testTarget(name: "InstantPageDocumentTests", dependencies: ["InstantPageDocument"] + values),
]

let documentPackages: [Package.Dependency] = document.isEmpty ? [] : [
    .package(name: "InstantPageRendering", path: "../InstantPageRendering"),
    .package(name: "LockdownMode", path: "../LockdownMode"),
    .package(name: "Loom", path: "../Loom"),
]
let systemPackages: [Package.Dependency] = !portableOnly ? [.package(name: "PlatformMac", path: "../PlatformMac")] : engine.isEmpty ? [] : [
    .package(name: "TelegramEngine", path: engine),
    .package(name: "TelegramMediaResources", path: "../TelegramMediaResources"),
]
let pagePackages: [Package.Dependency] = !hasPages ? [] : [
    .package(name: "SharedCore", path: "../SharedCore"),
    .package(name: "PlatformServices", path: "../PlatformServices"),
    .package(name: "InputDataUI", path: "../InputDataUI"),
    .package(name: "LoomTelegram", path: "../LoomTelegram"),
    .package(name: "TelegramTheme", path: "../TelegramTheme"),
    .package(name: "TelegramContext", path: "../TelegramContext"),
    .package(name: "TelegramUtils", path: "../TelegramUtils"),
    .package(name: "TelegramMedia", path: "../TelegramMedia"),
    .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
    .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
]

let noTargets: [Target] = []
let package = Package(
    name: "InstantPageUI",
    platforms: [.macOS(.v10_13)],
    products: hasPages ? [
        .library(name: "InstantPageUI", targets: ["InstantPageUI"]),
    ] : [],
    dependencies: documentPackages + systemPackages + pagePackages,
    targets: [
        .target(name: "InstantPageState"), .testTarget(name: "InstantPageStateTests", dependencies: ["InstantPageState"]),
    ] + document + (!hasPages ? noTargets : [
        .target(
            name: "InstantPageUI",
            dependencies: [
                "InstantPageDocument", "InstantPageState",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "InstantPageRendering", package: "InstantPageRendering"),
                .product(name: "TelegramMedia", package: "TelegramMedia"),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages", condition: nil),
                .product(name: "LockdownMode", package: "LockdownMode", condition: nil),
                .product(name: "LockdownDialogs", package: "LockdownMode"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes", condition: nil), .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/InstantPageUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "InstantPageUITests",
            dependencies: [
                "InstantPageDocument", "InstantPageUI",
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "InstantPageRendering", package: "InstantPageRendering"),
                .product(name: "SharedCore", package: "SharedCore"), .product(name: "UITestSupport", package: "TelegramUtils"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "TelegramMedia", package: "TelegramMedia"),
            ] + (portableOnly ? [.product(name: "LoomSignalBridge", package: "SharedCore")] : [.product(name: "PlatformMac", package: "PlatformMac")]),
            path: "Tests/InstantPageUITests"),
    ])
)
