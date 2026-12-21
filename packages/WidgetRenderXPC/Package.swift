// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "WidgetRenderXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "WidgetRenderXPC", targets: ["WidgetRenderXPC"]),
        .library(name: "WidgetRenderServer", targets: ["WidgetRenderServer"]),
    ],
    dependencies: [
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "WidgetSandbox", path: "../../third-party/widget-sandbox"),
        .package(name: "twidget", path: "../../third-party/twidget"),
    ],
    targets: [
        .target(
            name: "WidgetRenderXPC",
            dependencies: [
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "BoundedMemory", package: "BoundedInflate"),
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
                .product(name: "WidgetSandboxProtocol", package: "WidgetSandbox"),
            ],
            path: "Sources/WidgetRenderXPC"),
        .target(
            name: "WidgetRenderNative",
            path: "Sources/WidgetRenderNative",
            linkerSettings: [.linkedFramework("Accelerate"), .linkedFramework("IOSurface")]),
        .target(
            name: "WidgetRenderServer",
            dependencies: [
                .product(name: "PlatformMac", package: "PlatformMac"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "BoundedMemory", package: "BoundedInflate"),
                .product(name: "LoomAssetServer", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
                "WidgetRenderNative",
                "WidgetRenderXPC",
                .product(name: "TwidgetRenderer", package: "twidget"),
                .product(name: "LiteHTML", package: "twidget"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
            ],
            path: "Sources/WidgetRenderServer"),
        .testTarget(
            name: "WidgetRenderXPCTests",
            dependencies: [
                "WidgetRenderNative",
                "WidgetRenderXPC",
                "WidgetRenderServer",
                .product(name: "BoundedMemory", package: "BoundedInflate"),
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "TwidgetRenderer", package: "twidget"),
                .product(name: "LiteHTML", package: "twidget"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
                .product(name: "WidgetSandboxNova", package: "WidgetSandbox"),
            ],
            path: "Tests/WidgetRenderXPCTests"),
    ]
)
