// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "FuzzDriver",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "FuzzDriver", targets: ["FuzzDriver"])],
    targets: [.target(name: "FuzzDriver")]
)
