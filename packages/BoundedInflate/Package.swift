// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "BoundedInflate",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "BoundedInflate", targets: ["BoundedInflate"]), .library(name: "BoundedInflateNative", targets: ["BoundedInflateNative"])],
    targets: [
        .target(name: "BoundedInflate"),
        .target(name: "BoundedInflateNative"),
        .testTarget(name: "BoundedInflateTests", dependencies: ["BoundedInflate", "BoundedInflateNative"]),
    ]
)
