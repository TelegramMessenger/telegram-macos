// swift-tools-version:5.5
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let webp = root.appendingPathComponent("core-xprojects/libwebp/build/libwebp/lib").path

let package = Package(
    name: "ImageDecodeXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ImageDecodeXPC", targets: ["ImageDecodeXPC"]),
        .library(name: "ImageDecodeServer", targets: ["ImageDecodeServer"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "libwebp", path: "../../submodules/libwebp"),
        .package(name: "Svg", path: "../Svg"),
    ],
    targets: [
        .target(name: "ImageDecodeTransportNative", linkerSettings: [.linkedFramework("CoreGraphics"), .linkedFramework("IOSurface")]),
        .target(name: "ImageDecodeTransport", dependencies: [
            "ImageDecodeTransportNative",
            .product(name: "BoundedMemory", package: "BoundedInflate"),
        ]),
        .target(name: "ImageDecodeXPC", dependencies: [
            .product(name: "PlatformServices", package: "PlatformServices"),
            "ImageDecodeTransport",
            "ImageDecodeTransportNative",
            .product(name: "BoundedMemory", package: "BoundedInflate"),
        ]),
        .target(name: "ImageDecodeNative", cSettings: [
            .unsafeFlags(["-I" + root.appendingPathComponent("submodules/libwebp/SharedHeaders/libwebp/include").path]),
        ]),
        .target(name: "ImageDecodeServer", dependencies: [
            "ImageDecodeTransport",
            .product(name: "BoundedInflateNative", package: "BoundedInflate"),
            .product(name: "BoundedMemory", package: "BoundedInflate"),
            "ImageDecodeTransportNative",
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
        .testTarget(name: "ImageDecodeXPCTests", dependencies: [
            .product(name: "PlatformServices", package: "PlatformServices"),
            "ImageDecodeXPC",
            "ImageDecodeServer",
            "ImageDecodeNative",
            "ImageDecodeTransportNative",
            .product(name: "BoundedMemory", package: "BoundedInflate"),
            .product(name: "libwebp", package: "libwebp"),
        ]),
    ]
)
