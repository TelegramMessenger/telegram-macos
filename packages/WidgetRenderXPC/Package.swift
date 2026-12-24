// swift-tools-version:5.5

import PackageDescription
import Foundation

let package = Package(
    name: "WidgetRenderXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "WidgetRenderContract", targets: ["WidgetRenderContract"]),
        .library(name: "WidgetRenderXPC", targets: ["WidgetRenderXPC"]),
        .library(name: "WidgetRenderServer", targets: ["WidgetRenderServer"]),
        .library(name: "WidgetRenderCore", targets: ["WidgetRenderCore"]),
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
            name: "WidgetRenderContract",
            dependencies: [.product(name: "PlatformServices", package: "PlatformServices")],
            path: "Sources/WidgetRenderContract"),
        .target(
            name: "WidgetRenderCore",
            dependencies: [
                "WidgetRenderContract",
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "BoundedInflateNative", package: "BoundedInflate", condition: .when(platforms: [.macOS])),
                .product(name: "BoundedInflate", package: "BoundedInflate", condition: .when(platforms: [.linux, .windows])),
            ],
            path: "Sources/WidgetRenderCore"),
        .target(
            name: "WidgetRenderXPC",
            dependencies: [
                "WidgetRenderContract",
                .product(name: "PlatformMac", package: "PlatformMac"),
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
            linkerSettings: [.linkedFramework("Accelerate", .when(platforms: [.macOS])), .linkedFramework("IOSurface", .when(platforms: [.macOS]))]),
        .target(
            name: "WidgetRenderServer",
            dependencies: [
                .product(name: "PlatformMac", package: "PlatformMac"),
                .product(name: "ServiceSandbox", package: "PlatformMac"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "BoundedMemory", package: "BoundedInflate"),
                .product(name: "LoomAssetServer", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
                "WidgetRenderCore",
                "WidgetRenderNative",
                "WidgetRenderXPC",
                .product(name: "TwidgetRenderer", package: "twidget"),
                .product(name: "LiteHTML", package: "twidget"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
            ],
            path: "Sources/WidgetRenderServer"),
        .testTarget(
            name: "WidgetRenderCoreTests",
            dependencies: [
                "WidgetRenderContract",
                "WidgetRenderCore",
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Tests/WidgetRenderCoreTests"),
        .testTarget(
            name: "WidgetRenderNativeTests",
            dependencies: [
                "WidgetRenderCore",
                "WidgetRenderNative",
            ],
            path: "Tests/WidgetRenderNativeTests"),
        .testTarget(
            name: "WidgetRenderXPCTests",
            dependencies: [
                "WidgetRenderCore",
                "WidgetRenderNative",
                "WidgetRenderXPC",
                "WidgetRenderServer",
                .product(name: "BoundedMemory", package: "BoundedInflate"),
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "PlatformMac", package: "PlatformMac"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "TwidgetRenderer", package: "twidget"),
                .product(name: "LiteHTML", package: "twidget"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
                .product(name: "WidgetSandboxNova", package: "WidgetSandbox"),
            ],
            path: "Tests/WidgetRenderXPCTests"),
    ]
)

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

if portableOnly {
    package.dependencies.removeAll { ["PlatformMac", "Loom", "WidgetSandbox", "twidget"].contains($0.name) }
    package.products.removeAll { ["WidgetRenderXPC", "WidgetRenderServer"].contains($0.name) }
    package.targets.removeAll { ["WidgetRenderXPC", "WidgetRenderServer", "WidgetRenderXPCTests"].contains($0.name) }
}
