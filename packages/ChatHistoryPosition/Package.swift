// swift-tools-version:5.9

import PackageDescription

var products: [Product] = [
    .library(name: "ChatHistoryPosition", targets: ["ChatHistoryPosition"]),
    .library(name: "ChatHistoryChanges", targets: ["ChatHistoryChanges"]),
]

var dependencies: [Package.Dependency] = [
    .package(name: "TelegramRust", path: "../TelegramRust"),
]

var targets: [Target] = [
    .target(
        name: "ChatHistoryPosition",
        dependencies: [.product(name: "TelegramRust", package: "TelegramRust")],
        path: "Sources/ChatHistoryPosition"),
    .target(
        name: "ChatHistoryChanges",
        dependencies: [.product(name: "TelegramRust", package: "TelegramRust")],
        path: "Sources/ChatHistoryChanges"),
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
