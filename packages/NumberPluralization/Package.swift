// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "NumberPluralization",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "NumberPluralization", targets: ["NumberPluralization"])],
    targets: [
        .target(name: "NumberPluralization"),
        .testTarget(name: "NumberPluralizationTests", dependencies: ["NumberPluralization"]),
    ]
)
