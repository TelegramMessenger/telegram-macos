// swift-tools-version:5.5
import Foundation
import PackageDescription

let package = Package(
    name: "Svg",
    products: [
        .library(name: "Svg", targets: ["Svg"]),
        .library(name: "SvgPlayback", targets: ["SvgPlayback"]),
    ],
    targets: [
        .target(name: "Svg", dependencies: ["SvgPlayback"], path: ".", sources: ["Sources/Svg.m", "Sources/nanosvg.c"], publicHeadersPath: "PublicHeaders/Svg", linkerSettings: [.linkedFramework("CoreGraphics")]),
        .target(name: "SvgPlayback"),
        .testTarget(name: "SvgPlaybackTests", dependencies: ["SvgPlayback"]),
    ]
)

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

if portableOnly {
package.products.removeAll { $0.name == "Svg" }
package.targets.removeAll { $0.name == "Svg" }
}
