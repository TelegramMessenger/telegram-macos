// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "ChatActivityGeometry",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatActivityGeometry", targets: ["ChatActivityGeometry"]),
    ],
    targets: [
        .target(name: "ChatActivityGeometry"),
    ]
)
