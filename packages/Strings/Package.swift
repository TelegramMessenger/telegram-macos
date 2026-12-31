// swift-tools-version:5.5

import Foundation
import PackageDescription

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1" && (ProcessInfo.processInfo.environment["TELEGRAM_ENGINE"] ?? "").isEmpty
#else
let portableOnly = true
#endif

let nativePackages: [Package.Dependency]
let nativeColors: [Target.Dependency]
if !portableOnly {
nativePackages = [.package(name: "PlatformMac", path: "../PlatformMac")]
nativeColors = [.product(name: "PlatformColorMac", package: "PlatformMac", condition: .when(platforms: [.macOS]))]
} else {
nativePackages = []
nativeColors = []
}

let package = Package(
    name: "Strings",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "Strings",
            targets: ["Strings"]),
        .library(
            name: "IdentifiedEquatable",
            targets: ["IdentifiedEquatable"]),
        .library(
            name: "Colors",
            targets: ["Colors"]),
        .library(
            name: "PhoneNumbers",
            targets: ["PhoneNumbers"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ] + nativePackages,
    targets: [
        .target(
            name: "IdentifiedEquatable",
            dependencies: [],
            path: "Sources/IdentifiedEquatable"),
        .target(
            name: "Strings",
            dependencies: ["ColorLiterals", "IdentifiedEquatable", .product(name: "PlatformServices", package: "PlatformServices")],
            path: "Sources/Strings"),
        .target(
            name: "Colors",
            dependencies: ["Strings", .product(name: "LoomApp", package: "Loom", condition: .when(platforms: [.linux, .windows, .android])), .product(name: "LoomCore", package: "Loom", condition: .when(platforms: [.linux, .windows, .android])), .product(name: "PlatformServices", package: "PlatformServices")] + nativeColors,
            path: "Sources/Colors",
            exclude: portableOnly || ProcessInfo.processInfo.environment["LOOM_ANDROID_HOST"] != nil ? [] : ["Portable"]),
        .target(name: "ColorLiterals"),
        .target(name: "PhoneNumbers", dependencies: [.product(name: "PlatformServices", package: "PlatformServices")], exclude: ["LICENSE"]),
        .testTarget(name: "ColorLiteralsTests", dependencies: [.product(name: "LoomApp", package: "Loom"), "ColorLiterals", "Colors"]),
        .testTarget(name: "PhoneNumbersTests", dependencies: ["PhoneNumbers"]),
        .testTarget(name: "StringsTests", dependencies: ["Strings", .product(name: "PlatformServices", package: "PlatformServices")], exclude: ["Fixtures"]),
    ]
)
