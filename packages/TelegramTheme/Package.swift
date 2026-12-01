// swift-tools-version:5.5

import PackageDescription

let dependencies: [Target.Dependency] = [
    .product(name: "SharedCore", package: "SharedCore"),
]

let package = Package(
    name: "TelegramTheme",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramTheme", targets: ["TelegramTheme"]),
        .library(name: "TelegramThemeShare", targets: ["TelegramThemeShare"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "TelegramTheme",
            dependencies: dependencies,
            path: "Sources/TelegramTheme"),
        .target(
            name: "TelegramThemeShare",
            dependencies: dependencies,
            path: "Sources/TelegramThemeShare",
            swiftSettings: [.define("SHARE")]),
        .testTarget(
            name: "TelegramThemeShareTests",
            dependencies: ["TelegramThemeShare"] + dependencies,
            path: "Tests/TelegramThemeShareTests"),
    ]
)
