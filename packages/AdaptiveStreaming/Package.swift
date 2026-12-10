// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "AdaptiveStreaming",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "AdaptiveStreaming", targets: ["AdaptiveStreaming"])],
    targets: [.target(name: "AdaptiveStreaming")]
)
