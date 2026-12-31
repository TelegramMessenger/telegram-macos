// swift-tools-version:5.9
import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let loom2D: [Target.Dependency] = portableOnly ? [] : [.product(name: "Loom2D", package: "Loom")]
let macOnlyTestDeps: [Target.Dependency] = portableOnly ? [] : loom2D + [
    .product(name: "PlatformMac", package: "PlatformMac"),
    .product(name: "Loom3D", package: "Loom"),
    .product(name: "LoomAssetCore", package: "Loom"),
]

let package = Package(
    name: "LoomWidgets",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomWidgets", targets: ["LoomWidgets"]),
    ],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomCompilerXPC", path: "../LoomCompilerXPC"),
    ] + (portableOnly ? [] : [.package(name: "PlatformMac", path: "../PlatformMac")]),
    targets: [
        .target(
            name: "LoomWidgets",
            dependencies: [
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "LoomApp", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomAssetClient", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "Loom3D", package: "Loom"),
                .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ] + loom2D,
            path: "Sources/LoomWidgets"),
        .testTarget(
            name: "LoomWidgetsTests",
            dependencies: [
                "LoomWidgets",
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
                .product(name: "LoomCompilerServer", package: "LoomCompilerXPC"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ] + macOnlyTestDeps,
            path: "Tests/LoomWidgetsTests",
            exclude: portableOnly ? ["WidgetInputCaptureTests.swift"] : []),
    ]
)
