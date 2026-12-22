// swift-tools-version:5.5
import PackageDescription
import Foundation

#if os(Linux)
let package = Package(
    name: "ImageDecodeXPC",
    targets: [
        .target(name: "ImageDecodeValidation"),
        .testTarget(name: "ImageDecodeValidationTests", dependencies: ["ImageDecodeValidation"]),
    ]
)
#else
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
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "libwebp", path: "../../submodules/libwebp"),
        .package(name: "Svg", path: "../Svg"),
    ],
    targets: [
        .target(name: "ImageDecodeValidation"),
        .target(name: "ImageDecodeTransportNative", linkerSettings: [.linkedFramework("CoreGraphics"), .linkedFramework("IOSurface")]),
        .target(name: "ImageDecodeTransport", dependencies: [
            "ImageDecodeValidation",
            "ImageDecodeTransportNative",
            .product(name: "BoundedMemory", package: "BoundedInflate"),
        ]),
        .target(name: "ImageDecodeXPC", dependencies: [
            .product(name: "PlatformServices", package: "PlatformServices"),
            "ImageDecodeTransport",
            "ImageDecodeTransportNative",
            .product(name: "BoundedMemory", package: "BoundedInflate"),
        ]),
        .target(name: "ImageDecodeWebPNative", cSettings: [
            .unsafeFlags(["-I" + root.appendingPathComponent("submodules/libwebp/SharedHeaders/libwebp/include").path]),
        ], linkerSettings: [
            .unsafeFlags(["-L\(webp)"]),
            .linkedLibrary("webpdemux"),
            .linkedLibrary("webp"),
            .linkedLibrary("sharpyuv"),
        ]),
        .target(name: "ImageDecodeCore", dependencies: ["ImageDecodeValidation", "ImageDecodeWebPNative"]),
        .target(name: "ImageDecodeNative", dependencies: ["ImageDecodeWebPNative"], linkerSettings: [.linkedLibrary("z")]),
        .target(name: "ImageDecodeServer", dependencies: [
            "ImageDecodeCore",
            "ImageDecodeValidation",
            "ImageDecodeTransport",
            .product(name: "BoundedInflateNative", package: "BoundedInflate"),
            .product(name: "BoundedMemory", package: "BoundedInflate"),
            "ImageDecodeTransportNative",
            "ImageDecodeNative",
            .product(name: "ServiceSandbox", package: "PlatformMac"),
            .product(name: "Svg", package: "Svg"),
        ], linkerSettings: [
            .linkedFramework("CoreGraphics"),
            .linkedFramework("ImageIO"),
            .linkedFramework("IOSurface"),
            .linkedFramework("Accelerate"),
        ]),
        .testTarget(name: "ImageDecodeCoreTests", dependencies: ["ImageDecodeCore", "ImageDecodeValidation"]),
        .testTarget(name: "ImageDecodeValidationTests", dependencies: ["ImageDecodeValidation"]),
        .testTarget(name: "ImageDecodeXPCTests", dependencies: [
            .product(name: "PlatformServices", package: "PlatformServices"),
            "ImageDecodeXPC",
            "ImageDecodeServer",
            "ImageDecodeCore",
            "ImageDecodeNative",
            "ImageDecodeTransportNative",
            .product(name: "BoundedMemory", package: "BoundedInflate"),
            .product(name: "libwebp", package: "libwebp"),
        ]),
    ]
)

#endif
