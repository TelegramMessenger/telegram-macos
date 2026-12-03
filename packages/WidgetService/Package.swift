// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "WidgetService",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "WidgetServiceServer", targets: ["WidgetServiceServer"]),
    ],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "WidgetEngineXPC", path: "../WidgetEngineXPC"),
        .package(name: "WidgetRenderXPC", path: "../WidgetRenderXPC"),
        .package(name: "WidgetSandbox", path: "../../third-party/widget-sandbox"),
    ],
    targets: [
        .target(
            name: "WidgetServiceServer",
            dependencies: [
                .product(name: "BoundedInflateNative", package: "BoundedInflate"),
                .product(name: "WidgetEngineXPC", package: "WidgetEngineXPC"),
                .product(name: "WidgetEngineServer", package: "WidgetEngineXPC"),
                .product(name: "WidgetRenderXPC", package: "WidgetRenderXPC"),
                .product(name: "WidgetRenderServer", package: "WidgetRenderXPC"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
            ],
            path: "Sources/WidgetServiceServer"),
        .testTarget(
            name: "WidgetServiceTests",
            dependencies: [
                "WidgetServiceServer",
                .product(name: "WidgetEngineXPC", package: "WidgetEngineXPC"),
                .product(name: "WidgetEngineServer", package: "WidgetEngineXPC"),
                .product(name: "WidgetRenderXPC", package: "WidgetRenderXPC"),
                .product(name: "WidgetRenderServer", package: "WidgetRenderXPC"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
                .product(name: "WidgetSandboxNova", package: "WidgetSandbox"),
            ],
            path: "Tests/WidgetServiceTests"),
    ]
)
