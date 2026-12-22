// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "HiddenChats",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "HiddenChats", targets: ["HiddenChats"]),
        .library(name: "HiddenSpace", targets: ["HiddenSpace"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "HiddenChats",
            dependencies: [
                .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SharedCore", package: "SharedCore", condition: nil),
            ],
            path: "Sources/HiddenChats"),
        .testTarget(
            name: "HiddenChatsTests",
            dependencies: ["HiddenChats"],
            path: "Tests/HiddenChatsTests"),
        .target(
            name: "HiddenSpaceArgon2",
            path: "Sources/HiddenSpaceArgon2",
            exclude: ["LICENSE"],
            cSettings: [
                .define("ARGON2_NO_THREADS"),
                .headerSearchPath("."),
            ]),
        .target(
            name: "HiddenSpace",
            dependencies: ["HiddenSpaceArgon2"],
            path: "Sources/HiddenSpace"),
        .testTarget(
            name: "HiddenSpaceTests",
            dependencies: ["HiddenSpace"],
            path: "Tests/HiddenSpaceTests"),
    ]
)
