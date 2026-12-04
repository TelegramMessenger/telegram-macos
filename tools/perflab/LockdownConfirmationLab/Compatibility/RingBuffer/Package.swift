// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "RingBuffer",
    platforms: [.macOS(.v12)],
    products: [.library(name: "RingBuffer", targets: ["RingBuffer"])],
    targets: [
        .target(name: "RingBuffer", path: "Sources", publicHeadersPath: "include"),
    ]
)
