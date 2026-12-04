// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "IdentifiedEquatable",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "IdentifiedEquatable", targets: ["IdentifiedEquatable"])],
    targets: [.target(name: "IdentifiedEquatable")]
)
