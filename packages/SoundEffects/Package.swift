// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "SoundEffects",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "SoundEffects", targets: ["SoundEffects"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "SoundEffects",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/SoundEffects"),
    ]
)
