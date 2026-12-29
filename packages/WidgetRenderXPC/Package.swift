// swift-tools-version:5.5

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

var clientDependencies: [Target.Dependency] = [
    "WidgetRenderContract",
    .product(name: "PlatformServices", package: "PlatformServices"),
    .product(name: "LoomAssetWire", package: "Loom"),
    .product(name: "WidgetSandbox", package: "WidgetSandbox"),
    .product(name: "WidgetSandboxProtocol", package: "WidgetSandbox"),
]
if !portableOnly {
    clientDependencies.append(.product(name: "PlatformMac", package: "PlatformMac", condition: .when(platforms: [.macOS])))
}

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
        .package(name: "PlatformIsolation", path: "../PlatformIsolation"),
        .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramRust", path: "../TelegramRust"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "WidgetSandbox", path: "../../third-party/widget-sandbox"),
        .package(name: "twidget", path: "../../third-party/twidget"),
    ],
    targets: [
        .target(
            name: "WidgetRenderContract",
            dependencies: [.product(name: "PlatformServices", package: "PlatformServices"), .product(name: "TelegramRust", package: "TelegramRust")],
            path: "Sources/WidgetRenderContract"),
        .target(
            name: "WidgetRenderCore",
            dependencies: [
                "WidgetRenderContract",
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "BoundedInflateNative", package: "BoundedInflate", condition: .when(platforms: [.macOS])),
                .product(name: "BoundedInflate", package: "BoundedInflate", condition: .when(platforms: [.linux, .windows, .android])),
            ],
            path: "Sources/WidgetRenderCore"),
        .target(
            name: "WidgetRenderXPC",
            dependencies: clientDependencies,
            path: "Sources/WidgetRenderXPC"),
        .target(
            name: "WidgetRenderServer",
            dependencies: [
                .product(name: "PlatformMac", package: "PlatformMac"),
                .product(name: "IsolatedBulk", package: "PlatformMac"),
                .product(name: "ServiceSandbox", package: "PlatformMac"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "LoomAssetServer", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
                "WidgetRenderContract",
                "WidgetRenderCore",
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
                .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "IsolatedServiceChecks", package: "PlatformIsolation"),
            ],
            path: "Tests/WidgetRenderCoreTests"),
        .testTarget(
            name: "WidgetRenderXPCTests",
            dependencies: [
                "WidgetRenderCore",
                "WidgetRenderXPC",
                "WidgetRenderServer",
                .product(name: "BoundedMemory", package: "BoundedInflate"),
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "PlatformMac", package: "PlatformMac"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "IsolatedServiceChecks", package: "PlatformIsolation"),
                .product(name: "TwidgetRenderer", package: "twidget"),
                .product(name: "LiteHTML", package: "twidget"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
                .product(name: "WidgetSandboxNova", package: "WidgetSandbox"),
            ],
            path: "Tests/WidgetRenderXPCTests"),
    ]
)

if portableOnly {
    package.dependencies.removeAll { ["PlatformMac", "twidget"].contains($0.name) }
    package.products.removeAll { $0.name == "WidgetRenderServer" }
    package.targets.removeAll { ["WidgetRenderServer", "WidgetRenderXPCTests"].contains($0.name) }
    var missing: [String] = []
#if os(Linux) || os(Windows)
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path + "/"
    let loom = folder + "../Loom"
    let sandbox = folder + "../../third-party/widget-sandbox"
    if FileManager.default.fileExists(atPath: loom) && !FileManager.default.fileExists(atPath: loom + "/Package.swift") {
        missing.append("Loom")
    }
    if FileManager.default.fileExists(atPath: sandbox)
        && (try? String(contentsOfFile: sandbox + "/Package.swift", encoding: .utf8))?.contains("#if os(macOS)") != true {
        missing.append("widget-sandbox")
    }
#elseif !os(macOS)
    missing.append("Linux")
#endif
    if missing.isEmpty {
        let process = Target.Dependency.product(name: "IsolatedProcess", package: "PlatformIsolation")
        let shared: [Target.Dependency] = ["WidgetRenderContract", process, .product(name: "PlatformServices", package: "PlatformServices")]
        package.targets += [
            .executableTarget(name: "WidgetServiceProbe", dependencies: shared, path: "Tests/WidgetServiceProbe"),
            .testTarget(
                name: "WidgetRenderProcessTests",
                dependencies: shared + ["WidgetRenderXPC", "WidgetServiceProbe", .product(name: "IsolatedServiceChecks", package: "PlatformIsolation"),
                                        .product(name: "WidgetSandbox", package: "WidgetSandbox")],
                path: "Tests/WidgetRenderProcessTests"),
        ]
    } else {
        package.dependencies.removeAll { ["Loom", "WidgetSandbox"].contains($0.name) }
        package.products.removeAll { $0.name == "WidgetRenderXPC" }
        package.targets.removeAll { $0.name == "WidgetRenderXPC" }
    }
}
