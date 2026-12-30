// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let platformServices = Package.Dependency.package(name: "PlatformServices", path: "../PlatformServices")
let package = Package(
    name: "LockdownMode",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LockdownMode", targets: ["LockdownMode"]),
        .library(name: "LockdownDialogs", targets: ["LockdownDialogs"]),
    ],
    dependencies: [
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        platformServices,
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ],
    targets: [
        .target(name: "LockdownMode", dependencies: [.product(name: "PlatformServices", package: "PlatformServices")]),
        .target(
            name: "LockdownDialogs",
            dependencies: [
                "LockdownMode",
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "TelegramRust", package: "TelegramRust"),
            ],
            path: "Sources/LockdownDialogs",
            resources: [.copy("Resources/LockdownWarning.tgs")]),
        .testTarget(name: "LockdownModeTests", dependencies: [
            "LockdownMode",
            .product(name: "PlatformServices", package: "PlatformServices"),
        ] + (portableOnly ? [] : [.product(name: "PlatformMac", package: "PlatformMac")]),
        swiftSettings: portableOnly ? [.define("LOOM_PORTABLE")] : nil),
        .testTarget(
            name: "LockdownDialogsTests",
            dependencies: [
                "LockdownDialogs", "LockdownMode",
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "UITestSupport", package: "TelegramUtils"),
            ],
            path: "Tests/LockdownDialogsTests"),
    ]
)

let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false
if portableOnly && hasEngine {
    package.dependencies = [platformServices] + ["ChatModeTypes", "InputDataUI", "Loom", "LoomTelegramAPI", "SharedCore", "TelegramContext", "TelegramRust", "TelegramTheme", "TelegramUtils"].map { .package(name: $0, path: "../" + $0) }
    package.targets.removeAll { $0.name == "LockdownDialogsTests" }
    package.targets.first { $0.name == "LockdownDialogs" }?.dependencies.append(.product(name: "LoomSignalBridge", package: "SharedCore"))
    package.targets.append(.testTarget(
        name: "LockdownDialogsTests",
        dependencies: ["LockdownDialogs", "LockdownMode", .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"), .product(name: "LoomUI", package: "Loom"), .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "UITestSupport", package: "TelegramUtils")],
        path: "Tests/LockdownDialogsTests",
        exclude: ["ConfirmationParticleRenderingTests.swift", "LockdownConfirmationSliderTests.swift"]))
} else if portableOnly {
    package.dependencies = [platformServices]
    package.products.removeAll { $0.name == "LockdownDialogs" }
    package.targets.removeAll { ["LockdownDialogs", "LockdownDialogsTests"].contains($0.name) }
}
