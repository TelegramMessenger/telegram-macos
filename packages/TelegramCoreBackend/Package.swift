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

let package = Package(
    name: "TelegramCoreBackend",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramCoreBackend", targets: ["TelegramCoreBackend"]),
        .library(name: "TelegramEngineBackend", targets: ["TelegramEngineBackend"]),
        .library(name: "LoomPeerAvatarsBackend", targets: ["LoomPeerAvatarsBackend"]),
    ],
    dependencies: [
        .package(name: "DocumentXPC", path: "../DocumentXPC"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "LocalAgent", path: "../../tools/agent-harness/Packages/LocalAgent"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramCallsCore", path: "../TelegramCallsCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "WalletContext", path: "../../submodules/telegram-ios/submodules/WalletContext"),
    ],
    targets: [
        .target(
            name: "TelegramEngineBackend",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "TextDetection", package: "LoomTelegramAPI"),
                .product(name: "CallDeviceRouting", package: "TelegramCallsCore"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
            ]
        ),
        .target(
            name: "LoomPeerAvatarsBackend",
            dependencies: [
                "TelegramEngineBackend",
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
            ]
        ),
        .target(
            name: "TelegramCoreBackend",
            dependencies: [
                "TelegramEngineBackend",
                "LoomPeerAvatarsBackend",
                .product(name: "DocumentXPC", package: "DocumentXPC"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LocalAgent", package: "LocalAgent"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "WalletContext", package: "WalletContext"),
            ]
        ),
        .testTarget(
            name: "TelegramEngineBackendTests",
            dependencies: [
                "TelegramEngineBackend",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
            ]
        ),
    ]
)

let engineModules = ["NetworkPrimitives", "Postbox", "SwiftSignalKit", "TelegramCore"]
let portableModules = ["FoundationUtils", "InAppSettings", "PlatformServices", "Strings", "TelegramMediaResources", "ThemeSettings"]
let portableDependencies: [Target.Dependency] = engineModules.map { .product(name: $0, package: "TelegramEngine") }
    + portableModules.map { .product(name: $0, package: $0) }
    + [
        .product(name: "CallDeviceRouting", package: "TelegramCallsCore"),
        .product(name: "Colors", package: "Strings"),
        .product(name: "LoomCore", package: "Loom"),
        .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
        .product(name: "TextDetection", package: "LoomTelegramAPI"),
    ]
let linuxPackages: [Package.Dependency] = [.package(name: "TelegramEngine", path: engine)]
    + (portableModules + ["Loom", "LoomTelegramAPI", "TelegramCallsCore"]).map { .package(name: $0, path: "../" + $0) }
let avatarModules = ["InputDataUI", "SharedCore", "TelegramTheme", "TelegramUtils"]
if portableOnly {
    package.products = [.library(name: "TelegramEngineBackend", targets: ["TelegramEngineBackend"]), .library(name: "LoomPeerAvatarsBackend", targets: ["LoomPeerAvatarsBackend"])]
    package.dependencies = linuxPackages + avatarModules.map { .package(name: $0, path: "../" + $0) }
    package.targets = [
        .target(name: "TelegramEngineBackend", dependencies: portableDependencies),
        .target(name: "LoomPeerAvatarsBackend", dependencies: portableDependencies + ["TelegramEngineBackend", .product(name: "LoomUI", package: "Loom")] + avatarModules.map { .product(name: $0, package: $0) }),
        .testTarget(name: "TelegramEngineBackendTests", dependencies: ["TelegramEngineBackend", .product(name: "LoomUI", package: "Loom")] + portableDependencies),
    ]
}
