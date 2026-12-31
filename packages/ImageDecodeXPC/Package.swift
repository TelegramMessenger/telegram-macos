// swift-tools-version:5.5
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let androidMedia = ProcessInfo.processInfo.environment["TELEGRAM_ANDROID_MEDIA_NATIVE"].flatMap { $0.isEmpty ? nil : $0 }
let webp = root.appendingPathComponent("core-xprojects/libwebp/build/libwebp/lib").path

let mac: TargetDependencyCondition = .when(platforms: [.macOS])
let others: TargetDependencyCondition = .when(platforms: [.linux, .windows, .android])

#if arch(arm64)
let processor = "arm64"
#else
let processor = "x64"
#endif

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
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ],
    targets: [
        .target(name: "ImageDecodeValidation", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
        .target(name: "ImageDecodeTransportNative"),
        .target(name: "ImageDecodeTransport", dependencies: [
            "ImageDecodeValidation",
            .product(name: "BoundedMemory", package: "BoundedInflate"),
            .product(name: "IsolatedBulk", package: "PlatformMac", condition: mac),
            .product(name: "MacPixels", package: "PlatformMac", condition: mac),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "TelegramRust", package: "TelegramRust"),
        ]),
        .target(name: "ImageDecodeXPC", dependencies: [
            .product(name: "Colors", package: "Strings", condition: others),
            .product(name: "LoomApp", package: "Loom", condition: others), .product(name: "LoomCore", package: "Loom", condition: others),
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
        .target(name: "ImageDecodeCore", dependencies: ["ImageDecodeValidation", .product(name: "TelegramRust", package: "TelegramRust")]),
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
        .testTarget(name: "ImageDecodeCacheTests", dependencies: ["ImageDecodeXPC", .product(name: "PlatformServices", package: "PlatformServices")]),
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
    package.dependencies = [.package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "BoundedInflate", path: "../BoundedInflate"), .package(name: "Loom", path: "../Loom"), .package(name: "Strings", path: "../Strings"), .package(name: "TelegramRust", path: "../TelegramRust")]
    #if os(macOS)
    package.dependencies.append(.package(name: "PlatformMac", path: "../PlatformMac"))
    let native = [["IsolatedBulk", "MacPixels"], ["MacPixels", "PlatformRasterMac"]].map { $0.map { Target.Dependency.product(name: $0, package: "PlatformMac", condition: mac) } }, transport: [Target.Dependency] = [.target(name: "ImageDecodeTransportNative", condition: mac)]
    #else
    let native: [[Target.Dependency]] = [[], []], transport: [Target.Dependency] = []
    #endif
    let libwebp = ProcessInfo.processInfo.environment["LOOM_PORTABLE_WEBP"] == "1" ? ["ImageDecodeWebPNative", "ImageDecodeWebP", "ImageDecodeCoreTests"] : []
    let kept: [String] = ["ImageDecodeCore"] + (transport.isEmpty ? [] : ["ImageDecodeTransportNative"]) + libwebp
    let transportParts: [Target.Dependency] = ["ImageDecodeValidation", memory, services, .product(name: "TelegramRust", package: "TelegramRust")] + native[0]
    let clientParts: [Target.Dependency] = ["ImageDecodeTransport", memory, services, .product(name: "Colors", package: "Strings"), .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom")] + transport + native[1]
    let portableTargets: [Target] = [
        .target(name: "ImageDecodeValidation", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
        .target(name: "ImageDecodeTIFF", dependencies: ["ImageDecodeValidation", .product(name: "BoundedInflate", package: "BoundedInflate"), .product(name: "TelegramRust", package: "TelegramRust")]),
        .testTarget(name: "ImageDecodeTIFFTests", dependencies: ["ImageDecodeTIFF"]),
        .target(name: "ImageDecodeHEIF", dependencies: ["ImageDecodeTIFF", "ImageDecodeValidation", .product(name: "TelegramRust", package: "TelegramRust")]),
        .testTarget(name: "ImageDecodeHEIFTests", dependencies: ["ImageDecodeHEIF"], exclude: ["Samples"]),
        .target(name: "ImageDecodeTransport", dependencies: transportParts),
        .target(name: "ImageDecodeXPC", dependencies: clientParts),
        .testTarget(name: "ImageDecodeCacheTests", dependencies: ["ImageDecodeXPC", .product(name: "PlatformServices", package: "PlatformServices")]),
        .testTarget(name: "ImageDecodeValidationTests", dependencies: ["ImageDecodeValidation"]),
        .testTarget(name: "ImageDecodeXPCTests", dependencies: ["ImageDecodeTransport", "ImageDecodeXPC", services],
                    sources: ["ClientSupport.swift"] + ["ClientCache", "ClientLifecycle", "File", "MainDelivery", "PortableColorSpace", "Redraw", "Starvation"].map { "ImageDecode\($0)Tests.swift" }),
    ]
    package.targets = package.targets.filter { kept.contains($0.name) } + portableTargets
    let ffmpeg = (androidMedia == nil ? [processor] : []).map { root.appendingPathComponent("core-xprojects/ffmpeg/build/" + $0).path }.first { FileManager.default.fileExists(atPath: $0 + "/include/libavcodec/avcodec.h") }
    let tiles: [Target.Dependency] = ffmpeg == nil ? [] : ["ImageDecodeHEIFTiles"]
    if let ffmpeg = ffmpeg {
        let libraries = ["avcodec", "avutil", "dav1d"].map { LinkerSetting.linkedLibrary($0) }, onLinux = [LinkerSetting.linkedLibrary("m", .when(platforms: [.linux]))], onWindows = [LinkerSetting.linkedLibrary("bcrypt", .when(platforms: [.windows]))]
        var decoderLinks: [LinkerSetting] = [.unsafeFlags(["-L" + ffmpeg + "/lib"]), .unsafeFlags(["-Xlinker", "-Bsymbolic"], .when(platforms: [.linux]))]
        decoderLinks += libraries
        decoderLinks += onLinux
        decoderLinks += onWindows
        package.targets += [
            .target(name: "ImageDecodeHEIFNative", cSettings: [.unsafeFlags(["-I" + ffmpeg + "/include"])], linkerSettings: decoderLinks),
            .target(name: "ImageDecodeHEIFTiles", dependencies: ["ImageDecodeHEIF", "ImageDecodeHEIFNative"]),
            .testTarget(name: "ImageDecodeHEIFTilesTests", dependencies: ["ImageDecodeHEIF", "ImageDecodeHEIFNative", "ImageDecodeHEIFTiles"]),
        ]
    }
    #if os(Linux) || os(Windows)
    let media = root.appendingPathComponent("core-xprojects/loom-media/build").path
    let mediaPath = androidMedia ?? (["libloom_media.a", "loom_media.lib"].contains { FileManager.default.fileExists(atPath: media + "/" + $0) } ? media : nil)
    #else
    let mediaPath = androidMedia
    #endif
    if let mediaPath = mediaPath {
        let process: Target.Dependency = .product(name: "IsolatedProcess", package: "PlatformIsolation")
        package.dependencies += [.package(name: "PlatformIsolation", path: "../PlatformIsolation"), .package(name: "Svg", path: "../Svg"), .package(name: "DocumentXPC", path: "../DocumentXPC")]
        let imageService = "ImageDecodeService"
        package.products.append(androidMedia == nil ? .executable(name: imageService, targets: [imageService]) : .library(name: imageService, type: .dynamic, targets: [imageService]))
        let serviceParts: [Target.Dependency] = ["ImageDecodeCore", "ImageDecodeHEIF", "ImageDecodeTIFF", "ImageDecodeTransport", "ImageDecodeValidation", "LoomMediaNative", process, services, "Svg", .product(name: "TelegramRust", package: "TelegramRust"), .product(name: "BoundedInflate", package: "BoundedInflate", condition: .when(platforms: [.linux, .windows])), .product(name: "BoundedInflateNative", package: "BoundedInflate"), .product(name: "DocumentIcons", package: "DocumentXPC")] + (androidMedia == nil ? [.product(name: "DocumentPDF", package: "DocumentXPC", condition: .when(platforms: [.linux]))] : []) + tiles
        package.targets += [
            .target(name: "LoomMediaNative", cSettings: [.unsafeFlags(["-I" + root.appendingPathComponent("packages/Loom/Devkit/media/include").path])],
                    linkerSettings: [.unsafeFlags(["-L" + mediaPath]), .linkedLibrary(androidMedia == nil ? "loom_media" : "telegram_rust")] + ["ntdll", "userenv", "ws2_32", "dbghelp"].map { .linkedLibrary($0, .when(platforms: [.windows])) }),
            androidMedia == nil ? .executableTarget(name: imageService, dependencies: serviceParts) : .target(name: imageService, dependencies: serviceParts, exclude: ["main.swift"]),
        ]
        if androidMedia == nil {
            package.targets.append(.testTarget(name: "ImageDecodeProcessTests", dependencies: ["ImageDecodeService", "ImageDecodeXPC", process, services, .product(name: "IsolatedServiceChecks", package: "PlatformIsolation")] + tiles))
        }
        #if os(Windows)
        package.targets.first { $0.name == "ImageDecodeService" }?.dependencies.append(.product(name: "DocumentWindowsPDFNative", package: "DocumentXPC", condition: .when(platforms: [.windows])))
        #endif
    }
}
