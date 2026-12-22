// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "HotKey",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "HotKey", targets: ["HotKey"])],
    targets: [
        .target(name: "HotKey"),
        .testTarget(name: "HotKeyTests", dependencies: ["HotKey"]),
    ]
)
