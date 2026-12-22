// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "BoundedInflate",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "BoundedInflate", targets: ["BoundedInflate"]),
        .library(name: "BoundedInflateNative", targets: ["BoundedInflateNative"]),
        .library(name: "BoundedMemory", targets: ["BoundedMemory"]),
        .library(name: "ContentDigest", targets: ["ContentDigest"]),
    ],
    targets: [
        .target(name: "BoundedInflate"),
        .target(name: "BoundedInflateNative"),
        .target(name: "BoundedMemoryNative", linkerSettings: [.linkedFramework("Foundation"), .linkedFramework("CoreGraphics"), .linkedFramework("CoreVideo"), .linkedFramework("IOSurface")]),
        .target(name: "BoundedMemory", dependencies: ["BoundedMemoryNative"]),
        .target(name: "ContentDigest"),
        .testTarget(name: "BoundedInflateTests", dependencies: ["BoundedInflate", "BoundedInflateNative"]),
        .testTarget(name: "BoundedMemoryTests", dependencies: ["BoundedMemory"]),
        .testTarget(name: "ContentDigestTests", dependencies: ["ContentDigest"]),
    ]
)
