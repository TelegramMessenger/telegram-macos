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
] + (portableOnly ? [
    .product(name: "TelegramCore", package: "TelegramEngine"),
    .product(name: "TelegramMediaResources", package: "TelegramMediaResources"),
] : [.product(name: "SharedCore", package: "SharedCore")])
let document: [Target] = portableOnly && engine.isEmpty ? [] : [
    .target(name: "InstantPageDocument", dependencies: values + [
        .product(name: "LoomCore", package: "Loom"),
        .product(name: "MessageTypes", package: "ChatModeTypes"),
        .product(name: "TelegramRust", package: "TelegramRust"),
    ]),
    .testTarget(name: "InstantPageDocumentTests", dependencies: ["InstantPageDocument", .product(name: "LoomApp", package: "Loom")] + values),
]

let documentPackages: [Package.Dependency] = document.isEmpty ? [] : [
    .package(name: "InstantPageRendering", path: "../InstantPageRendering"),
    .package(name: "LockdownMode", path: "../LockdownMode"),
    .package(name: "Loom", path: "../Loom"),
    .package(name: "TelegramRust", path: "../TelegramRust"),
]
let systemPackages: [Package.Dependency] = !portableOnly ? [.package(name: "PlatformMac", path: "../PlatformMac")] : engine.isEmpty ? [] : [
    .package(name: "TelegramEngine", path: engine),
    .package(name: "TelegramMediaResources", path: "../TelegramMediaResources"),
]
let pagePackages: [Package.Dependency] = !hasPages ? [] : ["SharedCore", "PlatformServices", "InputDataUI", "LoomTelegram", "TelegramTheme", "TelegramContext", "TelegramUtils", "TelegramMedia", "TelegramMediaImages", "ChatModeTypes", "LoomTelegramAPI", "TelegramCoreBackend"].map { .package(name: $0, path: "../" + $0) }

let noTargets: [Target] = []
let pageUses: [Target.Dependency] = [
    "InstantPageDocument", "InstantPageState",
    .product(name: "LoomApp", package: "Loom"),
    .product(name: "LoomCore", package: "Loom"),
    .product(name: "LoomUI", package: "Loom"),
    .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
    .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
    .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
    .product(name: "TelegramMediaImages", package: "TelegramMediaImages", condition: nil),
    .product(name: "LockdownMode", package: "LockdownMode", condition: nil),
    .product(name: "LockdownDialogs", package: "LockdownMode"),
    .product(name: "ChatModeTypes", package: "ChatModeTypes", condition: nil), .product(name: "MessageTypes", package: "ChatModeTypes"), .product(name: "PlatformServices", package: "PlatformServices"),
    .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
] + ["SharedCore", "InputDataUI", "LoomTelegram", "LoomTelegramAPI", "InstantPageRendering", "TelegramMedia"].map { .product(name: $0, package: $0) }
let testUses: [Target.Dependency] = [
    "InstantPageDocument", "InstantPageUI",
    .product(name: "LoomCore", package: "Loom"),
    .product(name: "LoomUI", package: "Loom"),
    .product(name: "SharedCore", package: "SharedCore"), .product(name: "UITestSupport", package: "TelegramUtils"),
] + ["PlatformServices", "InputDataUI", "LoomTelegram", "LockdownMode", "InstantPageRendering", "TelegramContext", "TelegramMedia"].map { .product(name: $0, package: $0) } + (portableOnly ? [.product(name: "LoomSignalBridge", package: "SharedCore")] : [.product(name: "PlatformMac", package: "PlatformMac")])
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
            dependencies: pageUses,
            path: "Sources/InstantPageUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "InstantPageUITests",
            dependencies: testUses,
            path: "Tests/InstantPageUITests"),
    ])
)
