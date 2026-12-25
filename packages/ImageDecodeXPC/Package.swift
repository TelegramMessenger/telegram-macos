// swift-tools-version:5.5
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let webp = root.appendingPathComponent("core-xprojects/libwebp/build/libwebp/lib").path

let mac: TargetDependencyCondition = .when(platforms: [.macOS])
let others: TargetDependencyCondition = .when(platforms: [.linux, .windows, .android])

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
        .package(name: "Svg", path: "../Svg"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "Strings", path: "../Strings"),
    ],
    targets: [
        .target(name: "ImageDecodeValidation"),
        .target(name: "ImageDecodeTransportNative"),
        .target(name: "ImageDecodeTransport", dependencies: [
            "ImageDecodeValidation",
            .product(name: "BoundedMemory", package: "BoundedInflate"),
            .product(name: "IsolatedBulk", package: "PlatformMac", condition: mac),
            .product(name: "MacPixels", package: "PlatformMac", condition: mac),
            .product(name: "PlatformServices", package: "PlatformServices"),
        ]),
        .target(name: "ImageDecodeXPC", dependencies: [
            .product(name: "Colors", package: "Strings", condition: others),
            .product(name: "LoomCore", package: "Loom", condition: others),
            .product(name: "MacPixels", package: "PlatformMac", condition: mac),
            .product(name: "PlatformRasterMac", package: "PlatformMac", condition: mac),
            .product(name: "PlatformServices", package: "PlatformServices"),
            "ImageDecodeTransport",
            .target(name: "ImageDecodeTransportNative", condition: mac),
        ]),
        .target(name: "ImageDecodeWebPNative", cSettings: [
            .unsafeFlags(["-I" + root.appendingPathComponent("submodules/libwebp/SharedHeaders/libwebp/include").path]),
        ], linkerSettings: [
            .unsafeFlags(["-L\(webp)"]),
            .linkedLibrary("webpdemux"),
            .linkedLibrary("webp"),
            .linkedLibrary("sharpyuv"),
        ]),
        .target(name: "ImageDecodeCore", dependencies: ["ImageDecodeValidation"]),
        .target(name: "ImageDecodeWebP", dependencies: ["ImageDecodeCore", "ImageDecodeValidation", "ImageDecodeWebPNative"]),
        .target(name: "ImageDecodeNative", dependencies: ["ImageDecodeWebPNative"]),
        .target(name: "ImageDecodeServer", dependencies: [
            "ImageDecodeCore",
            "ImageDecodeValidation",
            "ImageDecodeTransport",
            .product(name: "BoundedInflateNative", package: "BoundedInflate"),
            .product(name: "BoundedMemory", package: "BoundedInflate"),
            "ImageDecodeTransportNative",
            "ImageDecodeNative",
            .product(name: "IsolatedXPC", package: "PlatformMac"),
            .product(name: "MacPixels", package: "PlatformMac"),
            .product(name: "PlatformImageMac", package: "PlatformMac"),
            .product(name: "PlatformRasterMac", package: "PlatformMac"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "Svg", package: "Svg"),
        ], linkerSettings: [
            .linkedFramework("CoreGraphics"),
            .linkedFramework("IOSurface"),
        ]),
        .testTarget(name: "ImageDecodeCacheTests", dependencies: ["ImageDecodeXPC"]),
        .testTarget(name: "ImageDecodeCoreTests", dependencies: ["ImageDecodeCore", "ImageDecodeValidation", "ImageDecodeWebP"]),
        .testTarget(name: "ImageDecodeValidationTests", dependencies: ["ImageDecodeValidation"]),
        .testTarget(name: "ImageDecodeXPCTests", dependencies: [
            .product(name: "IsolatedBulk", package: "PlatformMac"),
            .product(name: "PlatformImageMac", package: "PlatformMac"),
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
            .product(name: "MacPixels", package: "PlatformMac"),
        ], exclude: ["ImageDecodePortableColorSpaceTests.swift"]),
    ]
)

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
if portableOnly {
    let services: Target.Dependency = .product(name: "PlatformServices", package: "PlatformServices"), memory: Target.Dependency = .product(name: "BoundedMemory", package: "BoundedInflate")
    package.products = [.library(name: "ImageDecodeXPC", targets: ["ImageDecodeXPC"])]
    package.dependencies = [.package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "BoundedInflate", path: "../BoundedInflate"), .package(name: "Loom", path: "../Loom"), .package(name: "Strings", path: "../Strings")]
    let libwebp = ProcessInfo.processInfo.environment["LOOM_PORTABLE_WEBP"] == "1" ? ["ImageDecodeWebPNative", "ImageDecodeWebP", "ImageDecodeCoreTests"] : []
    package.targets = package.targets.filter { (["ImageDecodeCore"] + libwebp).contains($0.name) } + [
        .target(name: "ImageDecodeValidation"),
        .target(name: "ImageDecodeTIFF", dependencies: ["ImageDecodeValidation", .product(name: "BoundedInflate", package: "BoundedInflate")]),
        .testTarget(name: "ImageDecodeTIFFTests", dependencies: ["ImageDecodeTIFF"]),
        .target(name: "ImageDecodeHEIF", dependencies: ["ImageDecodeTIFF", "ImageDecodeValidation"]),
        .testTarget(name: "ImageDecodeHEIFTests", dependencies: ["ImageDecodeHEIF"], exclude: ["Samples"]),
        .target(name: "ImageDecodeTransport", dependencies: ["ImageDecodeValidation", memory, services]),
        .target(name: "ImageDecodeXPC", dependencies: ["ImageDecodeTransport", memory, services, .product(name: "Colors", package: "Strings"), .product(name: "LoomCore", package: "Loom")]),
        .testTarget(name: "ImageDecodeCacheTests", dependencies: ["ImageDecodeXPC"]),
        .testTarget(name: "ImageDecodeValidationTests", dependencies: ["ImageDecodeValidation"]),
        .testTarget(name: "ImageDecodeXPCTests", dependencies: ["ImageDecodeTransport", "ImageDecodeXPC", services],
                    sources: ["ClientSupport.swift"] + ["ClientCache", "ClientLifecycle", "File", "MainDelivery", "PortableColorSpace", "Redraw", "Starvation"].map { "ImageDecode\($0)Tests.swift" }),
    ]
    let ffmpeg = ["arm64", "x64"].map { root.appendingPathComponent("core-xprojects/ffmpeg/build/" + $0).path }.first { FileManager.default.fileExists(atPath: $0 + "/include/libavcodec/avcodec.h") }
    var tiles: [Target.Dependency] = []
    if let ffmpeg = ffmpeg {
        let libraries = ["avcodec", "avutil", "dav1d"].map { LinkerSetting.linkedLibrary($0) }
        let onLinux = [LinkerSetting.linkedLibrary("m", .when(platforms: [.linux]))], onWindows = [LinkerSetting.linkedLibrary("bcrypt", .when(platforms: [.windows]))]
        package.targets += [
            .target(name: "ImageDecodeHEIFNative", cSettings: [.unsafeFlags(["-I" + ffmpeg + "/include"])], linkerSettings: [.unsafeFlags(["-L" + ffmpeg + "/lib"]), .unsafeFlags(["-Xlinker", "-Bsymbolic"], .when(platforms: [.linux]))] + libraries + onLinux + onWindows),
            .target(name: "ImageDecodeHEIFTiles", dependencies: ["ImageDecodeHEIF", "ImageDecodeHEIFNative"]),
            .testTarget(name: "ImageDecodeHEIFTilesTests", dependencies: ["ImageDecodeHEIF", "ImageDecodeHEIFNative", "ImageDecodeHEIFTiles"]),
        ]
        tiles = ["ImageDecodeHEIFTiles"]
    }
    #if os(Linux) || os(Windows)
    let media = root.appendingPathComponent("core-xprojects/loom-media/build").path
    if ["libloom_media.a", "loom_media.lib"].contains(where: { FileManager.default.fileExists(atPath: media + "/" + $0) }) {
        let process: Target.Dependency = .product(name: "IsolatedProcess", package: "PlatformIsolation")
        package.dependencies += [.package(name: "PlatformIsolation", path: "../PlatformIsolation"), .package(name: "Svg", path: "../Svg"), .package(name: "DocumentXPC", path: "../DocumentXPC")]
        package.products.append(.executable(name: "ImageDecodeService", targets: ["ImageDecodeService"]))
        package.targets += [
            .target(name: "LoomMediaNative", cSettings: [.unsafeFlags(["-I" + root.appendingPathComponent("packages/Loom/Devkit/media/include").path])],
                    linkerSettings: [.unsafeFlags(["-L" + media]), .linkedLibrary("loom_media")] + ["ntdll", "userenv", "ws2_32", "dbghelp"].map { .linkedLibrary($0, .when(platforms: [.windows])) }),
            .executableTarget(name: "ImageDecodeService", dependencies: ["ImageDecodeCore", "ImageDecodeTIFF", "ImageDecodeTransport", "ImageDecodeValidation", "LoomMediaNative", process, services, "Svg", .product(name: "BoundedInflateNative", package: "BoundedInflate"), .product(name: "DocumentIcons", package: "DocumentXPC")]),
            .testTarget(name: "ImageDecodeProcessTests", dependencies: ["ImageDecodeService", "ImageDecodeXPC", process, services, .product(name: "IsolatedServiceChecks", package: "PlatformIsolation")]),
        ]
        package.targets.filter { $0.name == "ImageDecodeService" }.forEach { $0.dependencies += ["ImageDecodeHEIF"] + tiles }
        package.targets.filter { $0.name == "ImageDecodeProcessTests" }.forEach { $0.dependencies += tiles }
    }
    #endif
}
