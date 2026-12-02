// swift-tools-version:5.9

import PackageDescription
import Foundation

let labOnly = ProcessInfo.processInfo.environment["CHP_LAB_ONLY"] == "1"

var products: [Product] = [
    .library(name: "ChatHistoryPosition", targets: ["ChatHistoryPosition"]),
    .library(name: "ChatHistoryPositionLab", targets: ["ChatHistoryPositionLab"]),
    .library(name: "ChatHistoryChanges", targets: ["ChatHistoryChanges"]),
]

var dependencies: [Package.Dependency] = []

var targets: [Target] = [
    .target(
        name: "ChatHistoryPosition",
        path: "Sources/ChatHistoryPosition",
        swiftSettings: [.unsafeFlags(["-enforce-exclusivity=unchecked"], .when(configuration: .release))]),
    .target(
        name: "ChatHistoryPositionLab",
        dependencies: ["ChatHistoryPosition"],
        path: "Sources/ChatHistoryPositionLab"),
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
        dependencies: ["ChatHistoryPosition", "ChatHistoryPositionLab"],
        path: "Tests/ChatHistoryPositionTests"),
]

let package = Package(
    name: "ChatHistoryPosition",
    platforms: [.macOS(.v10_13)],
    products: products,
    dependencies: dependencies,
    targets: targets
)
