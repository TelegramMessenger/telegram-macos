// swift-tools-version:5.9

import Foundation
import PackageDescription

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let rust = Package.Dependency.package(name: "TelegramRust", path: "../TelegramRust")
let linkage: Product.Library.LibraryType? = portableOnly ? nil : .dynamic

let package = Package(
    name: "PlatformServices",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PlatformServices", type: linkage, targets: ["PlatformServices"]),
        .library(name: "PathRaster", targets: ["PathRaster"]),
        .library(name: "PlatformLinux", targets: ["PlatformLinux"]),
        .library(name: "PlatformWindows", targets: ["PlatformWindows"]),
        .library(name: "IsolatedServiceFixtures", targets: ["IsolatedServiceFixtures"]),
        .library(name: "NamedPipeFixtures", targets: ["NamedPipeFixtures"]),
        .library(name: "PlatformTestSupport", targets: ["PlatformTestSupport"]),
        .library(name: "SecurityKeyFixtures", targets: ["SecurityKeyFixtures"]),
    ],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        rust,
    ],
    targets: [
        .target(name: "PathRaster"),
        .target(name: "PlatformServices", dependencies: [
            "PathRaster", .product(name: "TelegramRust", package: "TelegramRust"),
            .target(name: "PlatformWindowsPathsNative", condition: .when(platforms: [.windows])),
            .target(name: "PlatformFileRename", condition: .when(platforms: [.linux])),
        ], linkerSettings: [.linkedLibrary("_FoundationICU", .when(platforms: [.linux, .windows]))]),
        .target(name: "PlatformFileRename"),
        .target(name: "PlatformLinux", dependencies: ["PlatformServices", .product(name: "ContentDigest", package: "BoundedInflate"), .product(name: "TelegramRust", package: "TelegramRust")]),
        .target(name: "CWinHTTP", linkerSettings: [.linkedLibrary("winhttp", .when(platforms: [.windows]))]),
        .target(name: "PlatformWindowsAudioNative", linkerSettings: ["winmm", "ole32"].map { .linkedLibrary($0, .when(platforms: [.windows])) }),
        .target(name: "PlatformWindowsBlockCipherNative", linkerSettings: [.linkedLibrary("bcrypt", .when(platforms: [.windows]))]),
        .target(name: "PlatformWindowsCodeSigningNative", linkerSettings: ["bcrypt", "crypt32", "version", "wintrust"].map { .linkedLibrary($0, .when(platforms: [.windows])) }),
        .target(name: "PlatformWindowsPathsNative", linkerSettings: [.linkedLibrary("ntdll", .when(platforms: [.windows]))]),
        .target(name: "PlatformWindowsTextNative", linkerSettings: ["ole32", "runtimeobject"].map { .linkedLibrary($0, .when(platforms: [.windows])) }),
        .target(name: "PlatformWindows", dependencies: [
            "PlatformServices",
            .product(name: "TelegramRust", package: "TelegramRust"),
            .target(name: "CWinHTTP", condition: .when(platforms: [.windows])),
            .target(name: "PlatformWindowsAudioNative", condition: .when(platforms: [.windows])),
            .target(name: "PlatformWindowsBlockCipherNative", condition: .when(platforms: [.windows])),
            .target(name: "PlatformWindowsCodeSigningNative", condition: .when(platforms: [.windows])),
            .target(name: "PlatformWindowsPathsNative", condition: .when(platforms: [.windows])),
            .target(name: "PlatformWindowsTextNative", condition: .when(platforms: [.windows])),
        ]),
        .target(name: "IsolatedServiceFixtures", path: "Tests/IsolatedServiceFixtures"),
        .target(name: "FontFixtures", path: "Tests/FontFixtures"),
        .target(name: "NamedPipeFixtures", path: "Tests/NamedPipeFixtures"),
        .target(name: "DesktopTestFixtures", dependencies: ["PlatformServices"], path: "Tests/DesktopTestFixtures"),
        .target(name: "PlatformTestSupport", dependencies: ["PlatformServices"], path: "Tests/PlatformTestSupport"),
        .target(name: "CallSoundFixtures", dependencies: ["PlatformServices"], path: "Tests/CallSoundFixtures"),
        .target(name: "SecurityKeyFixtures", dependencies: ["PlatformLinux", "PlatformServices", .product(name: "ContentDigest", package: "BoundedInflate")], path: "Tests/SecurityKeyFixtures"),
        .testTarget(name: "PlatformServicesTests", dependencies: ["CallSoundFixtures", "FontFixtures", "IsolatedServiceFixtures", "PathRaster", "PlatformServices", "PlatformTestSupport", .product(name: "TelegramRust", package: "TelegramRust")]),
        .testTarget(name: "PlatformLinuxTests", dependencies: ["CallSoundFixtures", "DesktopTestFixtures", "FontFixtures", "PlatformLinux", "PlatformServices", "PlatformTestSupport", "SecurityKeyFixtures", .product(name: "ContentDigest", package: "BoundedInflate")], exclude: ["Fixtures"]),
        .testTarget(name: "PlatformWindowsTests", dependencies: ["CallSoundFixtures", "DesktopTestFixtures", "FontFixtures", "PlatformServices", "PlatformTestSupport", "PlatformWindows"]),
    ]
)

#if os(Windows)
package.dependencies = [rust]
package.products.removeAll { ["PlatformLinux", "SecurityKeyFixtures"].contains($0.name) }
package.targets.removeAll { $0.name.hasPrefix("PlatformLinux") || $0.name == "SecurityKeyFixtures" }
#endif
