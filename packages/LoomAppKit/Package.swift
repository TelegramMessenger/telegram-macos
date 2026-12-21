// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "LoomAppKit",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "LoomAppKit", targets: ["LoomAppKit"])],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "Strings", path: "../Strings"),
        .package(name: "SSignalKit", path: "../../submodules/telegram-ios/submodules/SSignalKit")
    ],
    targets: [
        .target(name: "LoomAppKit", dependencies: [
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "PlatformMac", package: "PlatformMac"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUIShared", package: "Loom"),
            .product(name: "Strings", package: "Strings"),
            .product(name: "SwiftSignalKit", package: "SSignalKit")
        ], exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "LoomAppKitTests", dependencies: ["LoomAppKit", .product(name: "Strings", package: "Strings")])
    ]
)
