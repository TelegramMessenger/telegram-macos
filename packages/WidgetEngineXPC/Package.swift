// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "WidgetEngineXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "WidgetEngineXPC", targets: ["WidgetEngineXPC"]),
        .library(name: "WidgetEngineServer", targets: ["WidgetEngineServer"]),
    ],
    dependencies: [
        .package(name: "WidgetSandbox", path: "../../third-party/widget-sandbox"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "twidget", path: "../../third-party/twidget"),
    ],
    targets: [
        .target(
            name: "WidgetEngineXPC",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomWireBytes", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
                .product(name: "WidgetSandboxProtocol", package: "WidgetSandbox"),
            ],
            path: "Sources/WidgetEngineXPC"),
        .target(
            name: "WidgetEngineServer",
            dependencies: [
                "WidgetEngineXPC",
                .product(name: "LoomAssetServer", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
                .product(name: "WidgetSandboxNova", package: "WidgetSandbox"),
                .product(name: "WidgetSandboxProtocol", package: "WidgetSandbox"),
                .product(name: "LiteHTML", package: "twidget"),
            ],
            path: "Sources/WidgetEngineServer"),
        .testTarget(
            name: "WidgetEngineXPCTests",
            dependencies: ["WidgetEngineXPC", "WidgetEngineServer", .product(name: "WidgetSandbox", package: "WidgetSandbox"), .product(name: "WidgetSandboxNova", package: "WidgetSandbox")],
            path: "Tests/WidgetEngineXPCTests"),
    ]
)
