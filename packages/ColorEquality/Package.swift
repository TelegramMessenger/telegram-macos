// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "ColorEquality",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "ColorEquality", targets: ["ColorEquality"])],
    dependencies: [
        .package(name: "Colors", path: "../Colors"),
    ],
    targets: [
        .target(name: "ColorEquality", dependencies: [.product(name: "Colors", package: "Colors")]),
    ]
)
