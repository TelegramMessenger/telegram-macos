// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "HiddenSpace",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "HiddenSpace", targets: ["HiddenSpace"]),
    ],
    targets: [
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
