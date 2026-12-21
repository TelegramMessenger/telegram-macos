// swift-tools-version:5.9

import PackageDescription

var products: [Product] = [
    .library(name: "ChatHistoryPosition", targets: ["ChatHistoryPosition"]),
    .library(name: "ChatHistoryChanges", targets: ["ChatHistoryChanges"]),
]

var dependencies: [Package.Dependency] = []

var targets: [Target] = [
    .target(
        name: "ChatHistoryPosition",
        path: "Sources/ChatHistoryPosition",
        swiftSettings: [.unsafeFlags(["-enforce-exclusivity=unchecked"], .when(configuration: .release))]),
    .target(
        name: "ChatHistoryChanges",
        path: "Sources/ChatHistoryChanges",
        swiftSettings: [.unsafeFlags(["-enforce-exclusivity=unchecked"], .when(configuration: .release))]),
    .testTarget(
        name: "ChatHistoryChangesTests",
        dependencies: ["ChatHistoryChanges"],
        path: "Tests/ChatHistoryChangesTests"),
    .testTarget(
        name: "ChatHistoryPositionTests",
        dependencies: ["ChatHistoryPosition"],
        path: "Tests/ChatHistoryPositionTests"),
]

let package = Package(
    name: "ChatHistoryPosition",
    platforms: [.macOS(.v10_13)],
    products: products,
    dependencies: dependencies,
    targets: targets
)
