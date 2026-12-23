// swift-tools-version:5.5

import PackageDescription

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
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ],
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
            dependencies: ["Strings", .product(name: "PlatformServices", package: "PlatformServices")],
            path: "Sources/Colors"),
        .target(name: "ColorLiterals"),
        .testTarget(name: "ColorLiteralsTests", dependencies: ["ColorLiterals", "Colors"]),
        .testTarget(name: "StringsTests", dependencies: ["Strings"]),
    ]
)
