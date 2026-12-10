// swift-tools-version:5.7
import PackageDescription

let package = Package(
    name: "DuckLab",
    platforms: [.macOS(.v11)],
    dependencies: [
        .package(name: "NeuralActivityViews", path: "../../packages/NeuralActivityViews")
    ],
    targets: [
        .target(name: "DuckKit", dependencies: [.product(name: "NeuralActivityViews", package: "NeuralActivityViews")], path: "Sources/DuckKit"),
        .target(name: "Legacy", path: "Sources/Legacy"),
        .executableTarget(name: "DuckLab", dependencies: ["DuckKit", "Legacy"], path: "Sources/DuckLab"),
        .testTarget(name: "DuckKitTests", dependencies: ["DuckKit"], path: "Tests/DuckKitTests")
    ]
)
