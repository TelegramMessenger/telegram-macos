// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LoomApps",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomAppsCore", targets: ["LoomAppsCore"]),
        .library(name: "LoomAppsHost", targets: ["LoomAppsHost"]),
        .library(name: "LoomAppsBridge", targets: ["LoomAppsBridge"]),
        .executable(name: "loom-app-host", targets: ["LoomAppHostCLI"]),
    ],
    dependencies: [
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomStore", path: "../LoomStore"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(name: "LoomCompilerXPC", path: "../LoomCompilerXPC"),
    ],
    targets: [
        .target(
            name: "LoomAppsCore",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomStore", package: "LoomStore"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            ]),
        .target(
            name: "LoomAppsHost",
            dependencies: [
                .product(name: "PlatformMac", package: "PlatformMac"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                "LoomAppsCore",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
            ]),
        .target(
            name: "LoomAppsBridge",
            dependencies: [
                "LoomAppsCore",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            ],
            resources: [.copy("Demo")]),
        .executableTarget(
            name: "LoomAppHostCLI",
            dependencies: ["LoomAppsHost"]),
        .testTarget(
            name: "LoomAppsTests",
            dependencies: [
                "LoomAppsCore",
                "LoomAppsBridge",
                "LoomAppsHost",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomCompilerServer", package: "LoomCompilerXPC"),
                .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
    ]
)

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
#if os(Windows)
let absentTests = ["StandardIOTests.swift"]
#else
let absentTests: [String] = []
#endif

if portableOnly {
    package.dependencies.removeAll { $0.name == "PlatformMac" }
    package.products.removeAll { ["LoomAppsHost", "loom-app-host"].contains($0.name) }
    package.targets.removeAll { ["LoomAppsHost", "LoomAppHostCLI", "LoomAppsTests"].contains($0.name) }
    package.targets.append(.testTarget(
        name: "LoomAppsTests",
        dependencies: [
            "LoomAppsCore",
            "LoomAppsBridge",
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            .product(name: "PlatformServices", package: "PlatformServices"),
        ],
        exclude: ["LoomAppHostMenuTests.swift", "LoomAppsSmokeTests.swift"] + absentTests))
}
