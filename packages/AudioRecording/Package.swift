// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "AudioRecording",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AudioRecording", targets: ["AudioRecording"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "AudioRecording",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/AudioRecording"),
    ]
)
