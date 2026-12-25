// swift-tools-version:5.9
import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package = Package(
    name: "Svg",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "Svg", targets: ["Svg"]),
        .library(name: "SvgPlayback", targets: ["SvgPlayback"]),
    ],
    dependencies: portableOnly ? [] : [
        .package(name: "PlatformMac", path: "../PlatformMac"),
    ],
    targets: [
        .target(name: "Svg", dependencies: ["SvgPlayback"] + (portableOnly ? [] : [
            .product(name: "PlatformRasterMac", package: "PlatformMac", condition: .when(platforms: [.macOS])),
        ]), exclude: portableOnly ? [] : ["Portable"]),
        .testTarget(name: "SvgTests", dependencies: ["Svg", "SvgPlayback"], exclude: portableOnly ? [] : ["Portable"]),
        .target(name: "SvgPlayback"),
        .testTarget(name: "SvgPlaybackTests", dependencies: ["SvgPlayback"]),
    ]
)
