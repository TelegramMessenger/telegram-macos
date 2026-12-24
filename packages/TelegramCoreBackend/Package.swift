// swift-tools-version:5.9

import PackageDescription

let proxyClipboardTargets: [Target] = [
    .target(name: "ProxyClipboardInput"),
    .testTarget(name: "ProxyClipboardInputTests", dependencies: ["ProxyClipboardInput"]),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if portableOnly {
package = Package(
    name: "TelegramCoreBackend",
    products: [
        .library(name: "ProxyClipboardInput", targets: ["ProxyClipboardInput"]),
    ],
    targets: proxyClipboardTargets
)
} else {
package = Package(
    name: "TelegramCoreBackend",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramCoreBackend", targets: ["TelegramCoreBackend"]),
        .library(name: "ProxyClipboardInput", targets: ["ProxyClipboardInput"]),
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
    targets: proxyClipboardTargets + [
        .target(
            name: "TelegramEngineBackend",
            dependencies: [
                "ProxyClipboardInput",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "TextDetection", package: "LoomTelegramAPI"),
                .product(name: "CallDeviceRouting", package: "TelegramCallsCore"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
            ]
        ),
        .target(
            name: "TelegramCoreBackend",
            dependencies: [
                "TelegramEngineBackend",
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
            name: "TelegramCoreBackendTests",
            dependencies: [
                "TelegramCoreBackend", "TelegramEngineBackend",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "SharedCore", package: "SharedCore"),
            ]
        ),
    ]
)
}
