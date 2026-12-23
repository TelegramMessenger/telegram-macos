// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "LoomAppKit",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "LoomAppKit", targets: ["LoomAppKit", "TGModernGrowingTextView"])],
    dependencies: [
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "SharedCore", path: "../SharedCore")
    ],
    targets: [
        .target(name: "TGModernGrowingTextView", publicHeadersPath: "."),
        .target(name: "LoomAppKit", dependencies: [
            "TGModernGrowingTextView",
            .product(name: "PlatformMac", package: "PlatformMac"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "SharedCore", package: "SharedCore")
        ], exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "LoomAppKitTests", dependencies: ["LoomAppKit", .product(name: "SharedCore", package: "SharedCore")])
    ]
)
