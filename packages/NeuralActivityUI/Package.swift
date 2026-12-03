// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "NeuralActivityUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "NeuralActivityUI", targets: ["NeuralActivityUI"]),
    ],
    targets: [
        .target(
            name: "NeuralActivityUI",
            path: "Sources/NeuralActivityUI",
            swiftSettings: [
                .unsafeFlags(["-O"], .when(configuration: .debug)),
            ]),
    ]
)
