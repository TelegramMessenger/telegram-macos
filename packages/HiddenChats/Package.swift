// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "HiddenChats",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "HiddenChats", targets: ["HiddenChats"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "HiddenSpace", path: "../HiddenSpace"),
    ],
    targets: [
        .target(
            name: "HiddenChats",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore", condition: nil),
                .product(name: "HiddenSpace", package: "HiddenSpace", condition: nil),
            ],
            path: "Sources/HiddenChats"),
        .testTarget(
            name: "HiddenChatsTests",
            dependencies: ["HiddenChats"],
            path: "Tests/HiddenChatsTests"),
    ]
)
