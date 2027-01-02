// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "LoomAppKit",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomAppKit", targets: ["LoomAppKit"]),
        .library(name: "WindowChrome", targets: ["WindowChrome"]),
    ],
    dependencies: [
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "SharedCore", path: "../SharedCore")
    ],
    targets: [
        .target(name: "WindowChrome", dependencies: [
            .product(name: "LoomApp", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "PlatformServices", package: "PlatformServices"),
        ], exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .target(name: "LoomAppKit", dependencies: [
            "WindowChrome",
            .product(name: "PlatformMac", package: "PlatformMac"), .product(name: "PlatformTextMac", package: "PlatformMac"),
            .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "SharedCore", package: "SharedCore")
        ], exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "WindowChromeTests", dependencies: ["WindowChrome", .product(name: "LoomApp", package: "Loom"), .product(name: "LoomUI", package: "Loom")]),
        .testTarget(name: "LoomAppKitTests", dependencies: ["LoomAppKit", .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "SharedCore", package: "SharedCore")])
    ]
)

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
if portableOnly {
    package.products = [.library(name: "WindowChrome", targets: ["WindowChrome"])]
    package.dependencies = ["Loom", "LoomTelegram", "PlatformServices"].map { .package(name: $0, path: "../" + $0) }
    package.targets.removeAll { !["WindowChrome", "WindowChromeTests"].contains($0.name) }
}
