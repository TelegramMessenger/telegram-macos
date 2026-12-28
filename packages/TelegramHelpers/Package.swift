// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let macPackages: [Package.Dependency] = portableOnly ? [] : [.package(name: "PlatformMac", path: "../PlatformMac")]
let macTests: [Target.Dependency] = portableOnly ? [] : [.product(name: "PlatformMac", package: "PlatformMac")]

let package = Package(
    name: "TelegramHelpers",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramHelpers", targets: ["TelegramHelpers"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "Strings", path: "../Strings"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ] + macPackages,
    targets: [
        .target(
            name: "TelegramHelpers",
            dependencies: [
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "PhoneNumbers", package: "Strings"),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "ZipArchive", package: "BoundedInflate"),
                .product(name: "TelegramRust", package: "TelegramRust"),
            ],
            path: "Sources/TelegramHelpers",
            resources: [.copy("EmojiReplacements/Shortcuts.json")]),
        .testTarget(
            name: "TelegramHelpersTests",
            dependencies: [
                "TelegramHelpers",
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"), .product(name: "BoundedInflate", package: "BoundedInflate"), .product(name: "ContentDigest", package: "BoundedInflate"),
            ] + macTests,
            path: "Tests/TelegramHelpersTests"),
    ]
)
