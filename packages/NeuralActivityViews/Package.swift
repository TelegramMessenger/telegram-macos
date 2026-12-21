// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "NeuralActivityViews",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "NeuralActivityViews", targets: ["NeuralActivityViews"]),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "NeuralActivityViews",
            dependencies: [],
            path: "Sources/NeuralActivityViews",
            swiftSettings: [
                .unsafeFlags(["-O"], .when(configuration: .debug)),
            ]),
    ]
)
