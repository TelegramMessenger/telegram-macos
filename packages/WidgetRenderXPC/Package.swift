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
        .package(name: "WidgetSandbox", path: "../../third-party/widget-sandbox"),
        .package(name: "twidget", path: "../../third-party/twidget"),
    ],
    targets: [
        .target(
            name: "WidgetRenderXPC",
            dependencies: [
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
                .product(name: "WidgetSandboxProtocol", package: "WidgetSandbox"),
            ],
            path: "Sources/WidgetRenderXPC"),
        .target(
            name: "WidgetRenderServer",
            dependencies: [
                "WidgetRenderXPC",
                .product(name: "TwidgetRenderer", package: "twidget"),
                .product(name: "LiteHTML", package: "twidget"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
            ],
            path: "Sources/WidgetRenderServer"),
        .testTarget(
            name: "WidgetRenderXPCTests",
            dependencies: [
                "WidgetRenderXPC",
                "WidgetRenderServer",
                .product(name: "TwidgetRenderer", package: "twidget"),
                .product(name: "LiteHTML", package: "twidget"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
                .product(name: "WidgetSandboxNova", package: "WidgetSandbox"),
            ],
            path: "Tests/WidgetRenderXPCTests"),
    ]
)
