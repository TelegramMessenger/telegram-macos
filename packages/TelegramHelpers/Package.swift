// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "TelegramHelpers",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramHelpers", targets: ["TelegramHelpers"]),
    ],
    dependencies: [
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "Strings", path: "../Strings"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
    ],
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
            ],
            path: "Sources/TelegramHelpers"),
        .testTarget(
            name: "TelegramHelpersTests",
            dependencies: [
                "TelegramHelpers",
                .product(name: "PlatformMac", package: "PlatformMac", condition: .when(platforms: [.macOS])),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"), .product(name: "ContentDigest", package: "BoundedInflate"),
            ],
            path: "Tests/TelegramHelpersTests"),
    ]
)

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
if portableOnly {
    package.dependencies.removeAll { $0.name == "PlatformMac" }
    package.targets.removeAll { $0.isTest }
}
