// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "PlatformIsolation",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "IsolatedServiceChecks", targets: ["IsolatedServiceChecks", "IsolatedServiceProbes"]),
        .library(name: "IsolatedProcess", targets: ["IsolatedProcess"]),
        .library(name: "PlatformStandIns", targets: ["PlatformStandIns"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ],
    targets: [
        .target(name: "IsolatedServiceProbes"),
        .target(
            name: "IsolatedServiceChecks",
            dependencies: [
                "IsolatedServiceProbes",
                .product(name: "IsolatedServiceFixtures", package: "PlatformServices"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
        .target(name: "IsolatedProcessNative"),
        .target(
            name: "IsolatedProcess",
            dependencies: [
                "IsolatedProcessNative",
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]),
        .target(name: "PlatformStandIns", dependencies: [.product(name: "PlatformServices", package: "PlatformServices")], path: "Tests/PlatformStandIns"),
        .executableTarget(name: "IsolatedFixtureHelper", dependencies: ["IsolatedProcess", "IsolatedServiceChecks"]),
        .testTarget(
            name: "IsolatedProcessTests",
            dependencies: [
                "IsolatedFixtureHelper",
                "IsolatedProcess",
                "IsolatedProcessNative",
                "IsolatedServiceChecks",
                "IsolatedServiceProbes",
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
    ]
)
