// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package = Package(
    name: "TelegramHelpers",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramHelpers", targets: ["TelegramHelpers"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "Strings", path: "../Strings"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "Zip", path: "../../submodules/Zip"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
    ] + (portableOnly ? [] : [.package(name: "PlatformMac", path: "../PlatformMac")]),
    targets: [
        .target(
            name: "TelegramHelpers",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomGeometry", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PhoneNumbers", package: "Strings"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "ThemeInk", package: "TelegramTheme"),
                .product(name: "Zip", package: "Zip"),
                .product(name: "ContentDigest", package: "BoundedInflate"),
            ],
            path: "Sources/TelegramHelpers"),
        .testTarget(
            name: "TelegramHelpersTests",
            dependencies: [
                "TelegramHelpers",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "Zip", package: "Zip"),
                .product(name: "ContentDigest", package: "BoundedInflate"),
            ] + (portableOnly ? [] : [.product(name: "PlatformMac", package: "PlatformMac")]),
            path: "Tests/TelegramHelpersTests"),
    ]
)
