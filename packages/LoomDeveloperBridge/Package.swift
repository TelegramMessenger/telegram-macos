// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LoomDeveloperBridge",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomDeveloperBridge", targets: ["LoomDeveloperBridge"]),
        .library(name: "LoomDeveloperClient", targets: ["LoomDeveloperClient"])
    ],
    targets: [
        .target(name: "DeveloperSocket"),
        .target(name: "LoomDeveloperBridge", dependencies: ["DeveloperSocket"]),
        .target(name: "LoomDeveloperClient", dependencies: ["LoomDeveloperBridge"]),
        .testTarget(name: "LoomDeveloperBridgeTests", dependencies: ["DeveloperSocket", "LoomDeveloperBridge", "LoomDeveloperClient"])
    ]
)
