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
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "libwebp", path: "../../submodules/libwebp"),
        .package(name: "Svg", path: "../Svg"),
    ],
    targets: [
        .target(name: "ImageDecodeValidation"),
        .target(name: "ImageDecodeTransportNative"),
        .target(name: "ImageDecodeTransport", dependencies: [
            "ImageDecodeValidation",
            .product(name: "BoundedMemory", package: "BoundedInflate"),
            .product(name: "IsolatedBulk", package: "PlatformMac"),
            .product(name: "PlatformRasterMac", package: "PlatformMac"),
            .product(name: "PlatformServices", package: "PlatformServices"),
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
            .product(name: "IsolatedXPC", package: "PlatformMac"),
            .product(name: "PlatformRasterMac", package: "PlatformMac"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "Svg", package: "Svg"),
        ], linkerSettings: [
            .linkedFramework("CoreGraphics"),
            .linkedFramework("IOSurface"),
            .linkedFramework("Accelerate"),
        ]),
        .testTarget(name: "ImageDecodeCoreTests", dependencies: ["ImageDecodeCore", "ImageDecodeValidation"]),
        .testTarget(name: "ImageDecodeValidationTests", dependencies: ["ImageDecodeValidation"]),
        .testTarget(name: "ImageDecodeXPCTests", dependencies: [
            .product(name: "IsolatedBulk", package: "PlatformMac"),
            .product(name: "PlatformMac", package: "PlatformMac"),
            .product(name: "PlatformRasterMac", package: "PlatformMac"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            "ImageDecodeTransport",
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

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

if portableOnly {
    package.dependencies = []
    package.products = [.library(name: "ImageDecodeXPC", targets: ["ImageDecodeXPC"])]
    package.targets.removeAll { !["ImageDecodeValidation", "ImageDecodeWebPNative", "ImageDecodeCore", "ImageDecodeCoreTests", "ImageDecodeValidationTests"].contains($0.name) }
    package.targets += [
        .target(name: "ImageDecodeTransport", exclude: [
            "ImageDecodeImageIOPolicy.swift", "ImageDecodeIsolatedService.swift", "ImageDecodeOptions.swift",
            "ImageDecodeReply.swift", "ImageDecodeRequest.swift",
        ]),
        .target(name: "ImageDecodeXPC", dependencies: ["ImageDecodeTransport"], exclude: [
            "ImageDecodeClient.swift", "ImageDecodeConsumer.swift", "ImageDecodeMainDelivery.swift", "ImageDecodeRedraw.swift",
            "ImageDecodeTask.swift", "ImageDecodeWords.swift", "LocalImageImport.swift", "RemoteImageSource.swift", "ShareAttachmentLoader.swift",
        ]),
        .testTarget(name: "ImageDecodeXPCTests", dependencies: ["ImageDecodeXPC"], path: "Tests/ImageDecodeXPCTests/Cache"),
    ]
}
