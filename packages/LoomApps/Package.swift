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
        .package(name: "TelegramRust", path: "../TelegramRust"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(name: "LoomCompilerXPC", path: "../LoomCompilerXPC"),
        .package(name: "PlatformIsolation", path: "../PlatformIsolation"),
    ],
    targets: [
        .target(
            name: "LoomAppsCore",
            dependencies: [
                .product(name: "TelegramRust", package: "TelegramRust"),
                .product(name: "LoomApp", package: "Loom"),
                .product(name: "LoomStore", package: "LoomStore"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            ]),
        .target(
            name: "LoomAppsHost",
            dependencies: [
                .product(name: "PlatformMac", package: "PlatformMac"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                "LoomAppsCore",
                .product(name: "LoomApp", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
            ],
            exclude: ["Isolated", "Windows"]),
        .target(
            name: "LoomAppsBridge",
            dependencies: [
                "LoomAppsCore",
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTools", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "IsolatedProcess", package: "PlatformIsolation", condition: .when(platforms: [.linux, .windows, .android])),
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
                .product(name: "LoomApp", package: "Loom"),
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
#if os(macOS)
    package.products.removeAll { ["LoomAppsHost", "loom-app-host"].contains($0.name) }
    package.targets.removeAll { ["LoomAppsHost", "LoomAppHostCLI"].contains($0.name) }
    if let tests = package.targets.first(where: { $0.name == "LoomAppsTests" }) {
        tests.dependencies.removeAll { dependency in
            if case .byNameItem("LoomAppsHost", _) = dependency { return true }
            return false
        }
        tests.exclude = ["LoomAppHostMenuTests.swift", "LoomAppsSmokeTests.swift"]
    }
#else
    let host = package.targets.first { $0.name == "LoomAppsHost" }
    host?.dependencies.removeFirst()
    host?.dependencies.append(.product(name: "IsolatedProcess", package: "PlatformIsolation"))
    host?.exclude = ["Mac"]
    let tests = package.targets.first { $0.name == "LoomAppsTests" }
    tests?.dependencies += ["LoomAppHostCLI", .product(name: "IsolatedServiceChecks", package: "PlatformIsolation")]
    tests?.exclude = ["LoomAppHostMenuTests.swift"]
#if os(Windows)
    let windowsStack: LinkerSetting = .unsafeFlags(["-Xlinker", "/STACK:8388608"])
    var link = [windowsStack]
    let library = Context.environment["LOOM_HOST_LIBRARY"] ?? Context.packageDirectory + "/../Loom/Devkit/gpui/target/release"
    if FileManager.default.fileExists(atPath: library + "/loom_gpui.lib") {
        package.dependencies.append(.package(name: "LoomDesktop", path: "../Loom/Devkit/desktop"))
        host?.dependencies.append(.product(name: "LoomDesktopHost", package: "LoomDesktop"))
        host?.swiftSettings = [.define("LOOM_APP_WINDOW")]
        let manifest = Context.packageDirectory + "/../Loom/Devkit/desktop/windows/LoomDesktop.exe.manifest"
        link.append(.unsafeFlags(["-Xlinker", "/MANIFEST:EMBED", "-Xlinker", "/MANIFESTUAC:NO", "-Xlinker", "/MANIFESTINPUT:" + manifest]))
    }
    package.targets.first { $0.name == "LoomAppHostCLI" }?.linkerSettings = link
    tests?.exclude.append("StandardIOTests.swift")
    tests?.linkerSettings = [windowsStack]
#endif
#endif
}
