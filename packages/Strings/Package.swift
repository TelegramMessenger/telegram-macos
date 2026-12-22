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
        .library(
            name: "ColorEquality",
            targets: ["ColorEquality"]),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "IdentifiedEquatable",
            dependencies: [],
            path: "Sources/IdentifiedEquatable"),
        .target(
            name: "Strings",
            dependencies: ["ColorLiterals", "IdentifiedEquatable"],
            path: "Sources/Strings"),
        .target(
            name: "Colors",
            dependencies: ["Strings"],
            path: "Sources/Colors"),
        .target(
            name: "ColorEquality",
            dependencies: ["Colors"],
            path: "Sources/ColorEquality"),
        .target(name: "ColorLiterals"),
        .testTarget(name: "StringsTests", dependencies: ["Strings"]),
        .testTarget(name: "ColorLiteralsTests", dependencies: ["ColorLiterals", .target(name: "Colors", condition: .when(platforms: [.macOS]))]),
    ]
)
