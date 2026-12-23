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
        .target(name: "BoundedInflateNative", dependencies: [.target(name: "Zlib", condition: .when(platforms: [.linux]))]),
        .target(name: "BoundedMemoryNative", linkerSettings: [.linkedFramework("Foundation"), .linkedFramework("CoreGraphics"), .linkedFramework("CoreVideo"), .linkedFramework("IOSurface")]),
        .target(name: "BoundedMemory", dependencies: [.target(name: "BoundedMemoryNative", condition: .when(platforms: [.macOS]))]),
        .target(name: "ContentDigest"),
        .testTarget(name: "BoundedInflateTests", dependencies: ["BoundedInflate", "BoundedInflateNative", .target(name: "Zlib", condition: .when(platforms: [.linux]))]),
        .testTarget(name: "BoundedMemoryTests", dependencies: ["BoundedMemory"]),
        .testTarget(name: "ContentDigestTests", dependencies: ["ContentDigest"]),
        .target(name: "Zlib", path: "Sources/zlib", publicHeadersPath: "include", linkerSettings: [.linkedLibrary("z", .when(platforms: [.linux]))]),
    ]
)
