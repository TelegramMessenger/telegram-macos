// swift-tools-version:5.5
import Foundation
import PackageDescription

let windowsStack: LinkerSetting = .unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))

let package = Package(
    name: "LoomCompilerXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomCompilerXPC", targets: ["LoomCompilerXPC"]),
        .library(name: "LoomCompilerCore", targets: ["LoomCompilerCore"]),
        .library(name: "LoomCompilerServer", targets: ["LoomCompilerServer"]),
        .library(name: "LoomAssetHelper", targets: ["LoomAssetHelper"]),
        .library(name: "LoomAssetHelperServer", targets: ["LoomAssetHelperServer"]),
        .library(name: "LoomCMSHelperServer", targets: ["LoomCMSHelperServer"]),
        .library(name: "LoomTelegramAddons", targets: ["LoomTelegramAddons"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(name: "PlatformIsolation", path: "../PlatformIsolation"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ],
    targets: [
        .target(name: "LoomTelegramAddons", dependencies: [
            .product(name: "LoomTelegram", package: "LoomTelegram"),
        ]),
        .target(
            name: "LoomCompilerContract",
            dependencies: [
                .product(name: "LoomApp", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/LoomCompilerContract"),
        .target(
            name: "LoomCompilerCore",
            dependencies: [
                "LoomCompilerContract",
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomApp", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                "LoomTelegramAddons",
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/LoomCompilerCore"),
        .target(
            name: "LoomCompilerXPC",
            dependencies: [
                "LoomCompilerContract",
                .product(name: "LoomApp", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/LoomCompilerXPC"),
        .target(
            name: "LoomCompilerServer",
            dependencies: [
                "LoomCompilerCore",
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom", condition: .when(platforms: [.macOS])),
                .product(name: "IsolatedXPC", package: "PlatformMac", condition: .when(platforms: [.macOS])),
                .product(name: "IsolatedProcess", package: "PlatformIsolation", condition: .when(platforms: [.linux, .windows, .android])),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/LoomCompilerServer"),
        .target(
            name: "LoomAssetHelper",
            dependencies: [
                .product(name: "LoomAssetClient", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
        .target(
            name: "LoomAssetHelperServer",
            dependencies: [
                "LoomAssetHelper",
                .product(name: "IsolatedXPC", package: "PlatformMac", condition: .when(platforms: [.macOS])),
                .product(name: "IsolatedProcess", package: "PlatformIsolation", condition: .when(platforms: [.linux, .windows, .android])),
                .product(name: "LoomAssetCore", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
        .target(
            name: "LoomCMSHelperServer",
            dependencies: [
                "LoomAssetHelper",
                .product(name: "IsolatedXPC", package: "PlatformMac", condition: .when(platforms: [.macOS])),
                .product(name: "IsolatedProcess", package: "PlatformIsolation", condition: .when(platforms: [.linux, .windows, .android])),
                .product(name: "LoomCMSVerifierServer", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
        .testTarget(
            name: "LoomAssetHelperTests",
            dependencies: [
                "LoomAssetHelper",
                "LoomAssetHelperServer",
                "LoomCMSHelperServer",
                .product(name: "LoomAssetClient", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
        .testTarget(
            name: "LoomCompilerCoreTests",
            dependencies: [
                "LoomCompilerContract",
                "LoomCompilerCore",
                "LoomCompilerXPC",
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Tests/LoomCompilerCoreTests",
            linkerSettings: [windowsStack]),
        .testTarget(
            name: "LoomCompilerXPCTests",
            dependencies: [
                "LoomCompilerContract",
                "LoomCompilerCore",
                "LoomCompilerXPC",
                "LoomCompilerServer",
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                "LoomTelegramAddons",
                .product(name: "LoomTools", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Tests/LoomCompilerXPCTests",
            linkerSettings: [windowsStack]),
    ]
)

#if os(Linux) || os(Windows)
let services = [("LoomAssetService", "LoomAssetHelperServer"), ("LoomCompileService", "LoomCompilerServer")]
package.products += services.map { .executable(name: $0.0, targets: [$0.0]) }
package.targets += services.map { .executableTarget(name: $0.0, dependencies: [.target(name: $0.1)], linkerSettings: [windowsStack]) }
package.targets.append(.testTarget(name: "LoomCompilerProcessTests", dependencies: [
    "LoomAssetHelper",
    "LoomCompilerServer",
    "LoomCompilerXPC",
    .product(name: "IsolatedProcess", package: "PlatformIsolation"),
    .product(name: "IsolatedServiceChecks", package: "PlatformIsolation"),
    .product(name: "LoomAssetClient", package: "Loom"),
    .product(name: "LoomCompiler", package: "Loom"),
    .product(name: "LoomCore", package: "Loom"),
    .product(name: "LoomTelegram", package: "LoomTelegram"),
    .product(name: "LoomUI", package: "Loom"),
    .product(name: "PlatformServices", package: "PlatformServices"),
] + services.map { .target(name: $0.0) }, linkerSettings: [windowsStack]))
#elseif os(macOS)
if ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1" {
    package.products.removeAll { $0.name == "LoomCMSHelperServer" }
    package.targets.removeAll { ["LoomAssetHelperTests", "LoomCMSHelperServer"].contains($0.name) }
}
#endif
