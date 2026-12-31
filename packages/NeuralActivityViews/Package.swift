// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1" && (Context.environment["TELEGRAM_ENGINE"] ?? "").isEmpty
let platform: [Package.Dependency] = [.package(name: "PlatformMac", path: "../PlatformMac")]
let native: [Target.Dependency] = [.product(name: "PlatformMac", package: "PlatformMac", condition: .when(platforms: [.macOS]))]
#else
let portableOnly = false
let platform: [Package.Dependency] = []
let native: [Target.Dependency] = []
#endif

let package = Package(
    name: "NeuralActivityViews",
    platforms: [.macOS(.v10_13)],
    products: portableOnly ? [] : [
        .library(name: "NeuralActivityViews", targets: ["NeuralActivityViews"]),
    ],
    dependencies: [.package(name: "TelegramRust", path: "../TelegramRust")] + (portableOnly ? [] : [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ] + platform),
    targets: [
        .target(
            name: "NeuralActivityMotion",
            dependencies: [.product(name: "TelegramRust", package: "TelegramRust")],
            swiftSettings: [
                .unsafeFlags(["-O"], .when(configuration: .debug)),
            ]),
        .testTarget(name: "NeuralActivityMotionTests", dependencies: ["NeuralActivityMotion"]),
    ] + (portableOnly ? [] : [
        .target(
            name: "NeuralActivityViews",
            dependencies: [
                "NeuralActivityMotion",
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ] + native,
            path: "Sources/NeuralActivityViews",
            swiftSettings: [
                .unsafeFlags(["-O"], .when(configuration: .debug)),
            ]),
        .testTarget(
            name: "NeuralActivityViewsTests",
            dependencies: [
                "NeuralActivityMotion",
                "NeuralActivityViews",
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
    ])
)
