// swift-tools-version:5.9

import Foundation
import PackageDescription

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let linkage: Product.Library.LibraryType? = portableOnly ? nil : .dynamic

let package = Package(
    name: "PlatformServices",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PlatformServices", type: linkage, targets: ["PlatformServices"]),
        .library(name: "PlatformLinux", targets: ["PlatformLinux"]),
        .library(name: "PlatformWindows", targets: ["PlatformWindows"]),
        .library(name: "IsolatedServiceFixtures", targets: ["IsolatedServiceFixtures"]),
    ],
    targets: [
        .target(name: "PlatformServices"),
        .target(name: "PlatformLinux", dependencies: ["PlatformServices"]),
        .target(
            name: "PlatformWindowsAudioNative",
            linkerSettings: [.linkedLibrary("winmm", .when(platforms: [.windows]))]
        ),
        .target(
            name: "PlatformWindowsCodeSigningNative",
            linkerSettings: [
                .linkedLibrary("bcrypt", .when(platforms: [.windows])),
                .linkedLibrary("crypt32", .when(platforms: [.windows])),
                .linkedLibrary("version", .when(platforms: [.windows])),
                .linkedLibrary("wintrust", .when(platforms: [.windows])),
            ]
        ),
        .target(
            name: "PlatformWindows",
            dependencies: [
                "PlatformServices",
                .target(name: "PlatformWindowsAudioNative", condition: .when(platforms: [.windows])),
                .target(name: "PlatformWindowsCodeSigningNative", condition: .when(platforms: [.windows])),
            ]
        ),
        .target(name: "IsolatedServiceFixtures", path: "Tests/IsolatedServiceFixtures"),
        .testTarget(name: "PlatformServicesTests", dependencies: ["IsolatedServiceFixtures", "PlatformServices"]),
        .testTarget(name: "PlatformLinuxTests", dependencies: ["PlatformLinux", "PlatformServices"], exclude: ["Fixtures"]),
        .testTarget(name: "PlatformWindowsTests", dependencies: ["PlatformServices", "PlatformWindows"]),
    ]
)
