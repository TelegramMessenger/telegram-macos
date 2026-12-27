// swift-tools-version:5.9

import Foundation
import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
if portableOnly && engine.isEmpty {
    FileHandle.standardError.write(Data("TELEGRAM_ENGINE is not set: run tools/engine/stage.py <folder> and set it to the absolute path of that folder\n".utf8))
    exit(1)
}

let screenModules = ["InputDataUI", "LoomTelegram", "LoomTelegramAPI", "PlatformServices", "SharedCore", "TelegramContext", "TelegramTheme", "TelegramUtils"]
let screenDependencies: [Target.Dependency] = ["LoomCore", "LoomUI"].map { .product(name: $0, package: "Loom") }
    + screenModules.map { .product(name: $0, package: $0) }

let package = Package(
    name: "TelegramCoreBackend",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramCoreBackend", targets: ["TelegramCoreBackend"]),
        .library(name: "TelegramEngineBackend", targets: ["TelegramEngineBackend"]),
        .library(name: "TelegramScreenBackend", targets: ["TelegramScreenBackend"]),
    ],
    dependencies: [
        .package(name: "LocalAgent", path: "../../tools/agent-harness/Packages/LocalAgent"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ] + ["ChatModeTypes", "DocumentXPC", "EmojiCatalog", "HiddenChats", "InputDataUI", "Loom", "LoomTelegram", "LoomTelegramAPI", "PlatformServices", "SharedCore", "TelegramCallsCore", "TelegramContext", "TelegramLinks", "TelegramTheme", "TelegramUtils"].map { .package(name: $0, path: "../" + $0) },
    targets: [
        .target(
            name: "TelegramEngineBackend",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "TextDetection", package: "LoomTelegramAPI"),
                .product(name: "CallDeviceRouting", package: "TelegramCallsCore"),
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "PeerDisplayName", package: "TelegramUtils"),
                .product(name: "TelegramRust", package: "TelegramRust"),
            ] + ["LoomTelegramAPI", "EmojiCatalog", "HiddenChats", "PlatformServices", "SharedCore", "TelegramContext", "TelegramLinks"].map { .product(name: $0, package: $0) }
        ),
        .target(name: "TelegramScreenBackend", dependencies: ["TelegramEngineBackend", .product(name: "HiddenChats", package: "HiddenChats")] + screenDependencies),
        .target(
            name: "TelegramCoreBackend",
            dependencies: [
                "TelegramEngineBackend",
                "TelegramScreenBackend",
                .product(name: "LoomCore", package: "Loom"),
            ] + ["DocumentXPC", "LocalAgent", "LoomTelegramAPI", "PlatformServices", "SharedCore", "TelegramContext"].map { .product(name: $0, package: $0) }
        ),
        .testTarget(
            name: "TelegramEngineBackendTests",
            dependencies: [
                "TelegramEngineBackend", .product(name: "AccountTestSupport", package: "TelegramContext"),
                .product(name: "HiddenChats", package: "HiddenChats"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PeerDisplayName", package: "TelegramUtils"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
            ]
        ),
    ]
)

let engineModules = ["NetworkPrimitives", "Postbox", "SwiftSignalKit", "TelegramCore"]
let portableModules = ["FoundationUtils", "InAppSettings", "Localization", "PlatformServices", "Strings", "TelegramLinks", "TelegramMediaResources", "ThemeSettings"]
let portableDependencies: [Target.Dependency] = engineModules.map { .product(name: $0, package: "TelegramEngine") }
    + portableModules.map { .product(name: $0, package: $0) }
    + [
        .product(name: "CallDeviceRouting", package: "TelegramCallsCore"),
        .product(name: "ChatPermissions", package: "ChatModeTypes"),
        .product(name: "Colors", package: "Strings"),
        .product(name: "EmojiCatalog", package: "EmojiCatalog"),
        .product(name: "LoomCore", package: "Loom"),
        .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
        .product(name: "TelegramContext", package: "TelegramContext"),
        .product(name: "PeerDisplayName", package: "TelegramUtils"),
        .product(name: "TextDetection", package: "LoomTelegramAPI"),
        .product(name: "TelegramRust", package: "TelegramRust"),
    ]
#if os(Linux)
let securityKeys: [Target.Dependency] = ["PlatformLinux", "SecurityKeyFixtures"].map { .product(name: $0, package: "PlatformServices") }
#elseif os(Windows)
let securityKeys: [Target.Dependency] = [.product(name: "PlatformWindows", package: "PlatformServices")]
#else
let securityKeys: [Target.Dependency] = []
#endif
let screenPackages = screenModules.filter { !portableModules.contains($0) && $0 != "LoomTelegramAPI" }
let linuxPackages: [Package.Dependency] = [.package(name: "TelegramEngine", path: engine), .package(name: "TelegramRust", path: "../TelegramRust")]
    + (portableModules + screenPackages + ["ChatModeTypes", "EmojiCatalog", "HiddenChats", "Loom", "LoomTelegramAPI", "TelegramCallsCore"]).map { .package(name: $0, path: "../" + $0) }
if portableOnly {
    package.products = ["TelegramEngineBackend", "TelegramScreenBackend"].map { .library(name: $0, targets: [$0]) }
    package.dependencies = linuxPackages
    package.targets = [
        .target(name: "TelegramEngineBackend", dependencies: portableDependencies + [.product(name: "HiddenChats", package: "HiddenChats")]),
        .target(name: "TelegramScreenBackend", dependencies: ["TelegramEngineBackend", .product(name: "HiddenChats", package: "HiddenChats")] + screenDependencies),
        .testTarget(name: "TelegramEngineBackendTests", dependencies: [
            "TelegramEngineBackend", .product(name: "AccountTestSupport", package: "TelegramContext"),
            .product(name: "HiddenChats", package: "HiddenChats"),
            .product(name: "LoomUI", package: "Loom"),
        ] + securityKeys + portableDependencies),
        .testTarget(name: "TelegramScreenBackendTests", dependencies: ["TelegramEngineBackend", "TelegramScreenBackend"] + screenDependencies
            + ["Postbox", "TelegramCore"].map { .product(name: $0, package: "TelegramEngine") }
            + ["InAppSettings", "Strings", "ThemeSettings"].map { .product(name: $0, package: $0) }),
    ]
}
