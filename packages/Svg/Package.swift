// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "Svg",
    products: [
        .library(name: "Svg", targets: ["Svg"]),
        .library(name: "SvgCore", targets: ["SvgCore"]),
    ],
    targets: [
        .target(name: "SvgCore", path: ".", sources: ["Sources/Svg.m", "Sources/nanosvg.c"], publicHeadersPath: "PublicHeaders/SvgCore", linkerSettings: [.linkedFramework("CoreGraphics")]),
        .target(name: "Svg", dependencies: ["SvgCore"], path: ".", sources: ["Sources/SvgAppKit.m"], publicHeadersPath: "PublicHeaders/Svg", linkerSettings: [.linkedFramework("AppKit")]),
    ]
)
