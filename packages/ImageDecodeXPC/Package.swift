// swift-tools-version:5.5
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let webp = root.appendingPathComponent("core-xprojects/libwebp/build/libwebp/lib").path
let benchSettings: [SwiftSetting] = ProcessInfo.processInfo.environment["LOOM_BENCH"] == "1" ? [.define("LOOM_BENCH")] : []

let package = Package(
    name: "ImageDecodeXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ImageDecodeXPC", targets: ["ImageDecodeXPC"]),
        .library(name: "ImageDecodeServer", targets: ["ImageDecodeServer"]),
        .executable(name: "ImageDecodeBenchmark", targets: ["ImageDecodeBenchmark"]),
    ],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "IdentifiedEquatable", path: "../IdentifiedEquatable"),
        .package(name: "libwebp", path: "../../submodules/libwebp"),
        .package(name: "Svg", path: "../Svg"),
    ],
    targets: [
        .target(name: "ImageDecodeTransport"),
        .target(name: "ImageDecodeXPC", dependencies: ["ImageDecodeTransport", .product(name: "IdentifiedEquatable", package: "IdentifiedEquatable")], swiftSettings: benchSettings),
        .target(name: "ImageDecodeNative", cSettings: [
            .unsafeFlags(["-I" + root.appendingPathComponent("submodules/libwebp/SharedHeaders/libwebp/include").path]),
        ]),
        .target(name: "ImageDecodeServer", dependencies: [
            "ImageDecodeTransport",
            .product(name: "BoundedInflateNative", package: "BoundedInflate"),
            "ImageDecodeNative",
            .product(name: "SvgCore", package: "Svg"),
        ], linkerSettings: [
            .unsafeFlags(["-L\(webp)"]),
            .linkedLibrary("webp"),
            .linkedLibrary("webpdemux"),
            .linkedLibrary("sharpyuv"),
            .linkedFramework("CoreGraphics"),
            .linkedFramework("ImageIO"),
            .linkedFramework("IOSurface"),
            .linkedFramework("Accelerate"),
        ]),
        .executableTarget(name: "ImageDecodeBenchmark", dependencies: ["ImageDecodeXPC", "ImageDecodeServer", .product(name: "libwebp", package: "libwebp")]),
        .testTarget(name: "ImageDecodeXPCTests", dependencies: ["ImageDecodeXPC", "ImageDecodeServer", .product(name: "libwebp", package: "libwebp")]),
    ]
)
