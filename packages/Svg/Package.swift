// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "Svg",
    products: [
        .library(name: "Svg", targets: ["Svg"]),
    ],
    targets: [
        .target(name: "Svg", path: ".", sources: ["Sources/Svg.m", "Sources/nanosvg.c"], publicHeadersPath: "PublicHeaders/Svg", linkerSettings: [.linkedFramework("CoreGraphics")]),
    ]
)
