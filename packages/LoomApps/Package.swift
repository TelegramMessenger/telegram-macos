// swift-tools-version:5.9
import Foundation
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
            ],
            exclude: ["Windows"]),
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

if portableOnly {
    package.dependencies.removeAll { $0.name == "PlatformMac" }
#if os(Windows)
    let windowsStack: LinkerSetting = .unsafeFlags(["-Xlinker", "/STACK:8388608"])
    var link = [windowsStack]
    let isolation: Target.Dependency = .product(name: "IsolatedProcess", package: "PlatformIsolation")
    package.dependencies.append(.package(name: "PlatformIsolation", path: "../PlatformIsolation"))
    package.targets.first { $0.name == "LoomAppsBridge" }?.dependencies.append(isolation)
    if let host = package.targets.first(where: { $0.name == "LoomAppsHost" }) {
        host.dependencies.removeFirst()
        host.dependencies.append(isolation)
        host.exclude = ["Mac"]
        let library = Context.environment["LOOM_HOST_LIBRARY"] ?? Context.packageDirectory + "/../Loom/Devkit/gpui/target/release"
        if FileManager.default.fileExists(atPath: library + "/loom_gpui.lib") {
            package.dependencies.append(.package(name: "LoomDesktop", path: "../Loom/Devkit/desktop"))
            host.dependencies.append(.product(name: "LoomDesktopHost", package: "LoomDesktop"))
            host.swiftSettings = [.define("LOOM_APP_WINDOW")]
            let manifest = Context.packageDirectory + "/../Loom/Devkit/desktop/windows/LoomDesktop.exe.manifest"
            link.append(.unsafeFlags(["-Xlinker", "/MANIFEST:EMBED", "-Xlinker", "/MANIFESTUAC:NO", "-Xlinker", "/MANIFESTINPUT:" + manifest]))
        }
    }
    package.targets.first { $0.name == "LoomAppHostCLI" }?.linkerSettings = link
    if let tests = package.targets.first(where: { $0.name == "LoomAppsTests" }) {
        tests.dependencies += ["LoomAppHostCLI", .product(name: "IsolatedServiceChecks", package: "PlatformIsolation")]
        tests.exclude = ["LoomAppHostMenuTests.swift", "StandardIOTests.swift"]
        tests.linkerSettings = [windowsStack]
    }
#else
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
        exclude: ["LoomAppHostMenuTests.swift", "LoomAppsSmokeTests.swift"]))
#endif
}
