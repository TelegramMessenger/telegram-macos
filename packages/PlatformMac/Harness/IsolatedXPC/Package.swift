// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "IsolatedXPCHarness",
    platforms: [.macOS(.v10_15)],
    dependencies: [
        .package(name: "LoomCompilerXPC", path: "../../../LoomCompilerXPC"),
        .package(name: "PlatformIsolation", path: "../../../PlatformIsolation"),
        .package(name: "PlatformMac", path: "../.."),
        .package(name: "TelegramXPC", path: "../../../TelegramXPC"),
    ],
    targets: [
        .executableTarget(name: "Host", dependencies: [
            .product(name: "AudioDecodeXPC", package: "TelegramXPC"),
            .product(name: "CodeHighlightXPC", package: "TelegramXPC"),
            .product(name: "IsolatedServiceChecks", package: "PlatformIsolation"),
            .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
            .product(name: "PlatformMac", package: "PlatformMac"),
        ]),
        .executableTarget(name: "AudioDecodeService", dependencies: [.product(name: "AudioDecodeServer", package: "TelegramXPC")]),
        .executableTarget(name: "CodeHighlightService", dependencies: [.product(name: "CodeHighlightServer", package: "TelegramXPC")]),
        .executableTarget(name: "LoomCompileService", dependencies: [.product(name: "LoomCompilerServer", package: "LoomCompilerXPC")]),
        .executableTarget(name: "XPCFixtureHelper", dependencies: [
            .product(name: "IsolatedServiceChecks", package: "PlatformIsolation"),
            .product(name: "IsolatedXPC", package: "PlatformMac"),
        ]),
    ]
)
