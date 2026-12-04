// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "SelectorValues",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "SelectorValues", targets: ["SelectorValues"])],
    targets: [.target(name: "SelectorValues")]
)
