// swift-tools-version:5.9
import PackageDescription
import Foundation

let package = Package(
    name: "LoomWidgets",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomWidgets", targets: ["LoomWidgets"]),
    ],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomCompilerXPC", path: "../LoomCompilerXPC"),
    ],
    targets: [
        .target(
            name: "LoomWidgets",
            dependencies: [
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomAssetClient", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "Loom2D", package: "Loom"),
                .product(name: "Loom3D", package: "Loom"),
                .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/LoomWidgets"),
        .testTarget(
            name: "LoomWidgetsTests",
            dependencies: [
                "LoomWidgets",
                .product(name: "PlatformMac", package: "PlatformMac"),
                .product(name: "Loom2D", package: "Loom"),
                .product(name: "Loom3D", package: "Loom"),
                .product(name: "LoomAssetServer", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
                .product(name: "LoomCompilerServer", package: "LoomCompilerXPC"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Tests/LoomWidgetsTests"),
    ]
)

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

if portableOnly {
    let native = ["LoomAssetServer", "PlatformMac"]
    package.dependencies.removeAll { $0.name == "PlatformMac" }
    for target in package.targets {
        target.dependencies.removeAll {
            guard case let .productItem(name, _, _, _) = $0 else { return false }
            return native.contains(name)
        }
        if target.type == .test { target.exclude = ["WidgetInputCaptureTests.swift"] }
    }
}
