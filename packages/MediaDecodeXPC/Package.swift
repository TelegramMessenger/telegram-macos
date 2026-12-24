// swift-tools-version:5.5
import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if portableOnly {
#if os(Windows)
let posixSources = ["MediaDecodeClient.swift", "MediaDecodeFailurePolicy.swift", "MediaDecodeInput.swift"]
#else
let posixSources: [String] = []
#endif
package = Package(
    name: "MediaDecodeXPC",
    products: [.library(name: "MediaDecodeXPC", targets: ["MediaDecodeXPC"])],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformServices", path: "../PlatformServices")
    ],
    targets: [
        .target(name: "MediaDecodeValidation"),
        .target(name: "MediaDecodeXPC", dependencies: [
            "MediaDecodeValidation", .product(name: "ContentDigest", package: "BoundedInflate"), .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomGeometry", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices")
        ], exclude: posixSources),
        .testTarget(name: "MediaCrashJournalTests", dependencies: ["MediaDecodeValidation"]),
        .testTarget(name: "MediaDecodeXPCTests", dependencies: ["MediaDecodeXPC", "MediaDecodeValidation", .product(name: "PlatformServices", package: "PlatformServices")], exclude: [
            "MediaDecodeAdmissionTests.swift", "MediaDecodeAudioTests.swift", "MediaDecodeClientTests.swift", "MediaDecodeHelperTests.swift",
            "MediaDecodePixelTests.swift", "MediaDecodeThumbnailTests.swift", "MediaDecodeValidationTests.swift", "MediaDecodeVideoColorTests.swift", "Support.swift", "PortableMediaTests.swift"
        ])
    ]
)
#if os(Linux)
if ProcessInfo.processInfo.environment["MEDIA_DECODE_FFMPEG"] == "1" {
    package.dependencies += [.package(name: "PlatformIsolation", path: "../PlatformIsolation")]
    let process = Target.Dependency.product(name: "IsolatedProcess", package: "PlatformIsolation")
    let platform = Target.Dependency.product(name: "PlatformServices", package: "PlatformServices")
    let services = ["MediaDecodeService", "MediaDecodeStandbyService"]
    package.targets += [
        .target(name: "MediaDecodeSession", linkerSettings: ["avformat", "avcodec", "swresample", "avutil"].map { .linkedLibrary($0) }),
        .target(name: "MediaDecodeServer", dependencies: ["MediaDecodeSession", "MediaDecodeValidation", "MediaDecodeXPC", .product(name: "BoundedMemory", package: "BoundedInflate"), platform, process],
                exclude: ["MediaDecodeHelperStream.swift", "MediaDecodeService.swift", "MediaDecodeThumbnail.swift", "MediaDecodeTimingProbe.swift"]),
        .testTarget(name: "MediaDecodeSessionTests", dependencies: ["MediaDecodeSession", "MediaDecodeValidation", "MediaDecodeServer", "MediaDecodeXPC", platform, process] + services.map { .target(name: $0) })
    ]
    package.products += services.map { .executable(name: $0, targets: [$0]) }
    package.targets += services.map { .executableTarget(name: $0, dependencies: ["MediaDecodeServer"]) }
}
#endif
} else {
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let libraries = ["FFmpeg/build/ffmpeg/lib", "libvpx/build/libvpx/lib", "libopus/build/libopus/lib", "dav1d/build/dav1d/lib"]

let ffmpegIncludeFlag: String = "-I" + root.appendingPathComponent("core-xprojects/FFmpeg/build/ffmpeg/include").path
let ffmpegCSettings: [CSetting] = [CSetting.unsafeFlags([ffmpegIncludeFlag])]
let ffmpegLibraryFlags: [String] = libraries.map { (library: String) -> String in "-L" + root.appendingPathComponent("core-xprojects/" + library).path }
let ffmpegLibraryNames: [String] = ["avformat", "avcodec", "swresample", "avutil", "vpx", "opus", "dav1d", "z", "bz2"]
let ffmpegFrameworkNames: [String] = ["CoreVideo", "CoreMedia", "VideoToolbox", "AudioToolbox", "Accelerate", "CoreFoundation", "IOSurface"]
var ffmpegLinkerSettings: [LinkerSetting] = [LinkerSetting.unsafeFlags(ffmpegLibraryFlags)]
ffmpegLinkerSettings += ffmpegLibraryNames.map { (name: String) -> LinkerSetting in LinkerSetting.linkedLibrary(name) }
ffmpegLinkerSettings.append(LinkerSetting.linkedLibrary("iconv", .when(platforms: [.macOS])))
ffmpegLinkerSettings += ffmpegFrameworkNames.map { (name: String) -> LinkerSetting in LinkerSetting.linkedFramework(name, .when(platforms: [.macOS])) }

let mac: TargetDependencyCondition = .when(platforms: [.macOS])
let others: TargetDependencyCondition = .when(platforms: [.linux, .windows, .android])

package = Package(
    name: "MediaDecodeXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MediaDecodeXPC", targets: ["MediaDecodeXPC"]),
        .library(name: "MediaDecodeServer", targets: ["MediaDecodeServer"])
    ],
    dependencies: [
        .package(path: "../HLSPlayback"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices")
    ],
    targets: [
        .target(name: "MediaDecodeValidation"),
        .target(name: "MediaDecodeTransport", linkerSettings: [.linkedFramework("IOSurface"), .linkedFramework("CoreFoundation"), .linkedFramework("CoreVideo"), .linkedFramework("CoreGraphics"), .linkedFramework("Accelerate"), .linkedFramework("Foundation")]),
        .target(name: "MediaDecodeXPC", dependencies: ["MediaDecodeValidation", .target(name: "MediaDecodeTransport", condition: mac), .product(name: "PlatformRasterMac", package: "PlatformMac", condition: mac), .product(name: "BoundedMemory", package: "BoundedInflate"), .product(name: "LoomCore", package: "Loom", condition: others), .product(name: "LoomGeometry", package: "Loom", condition: others), .product(name: "ContentDigest", package: "BoundedInflate"), .product(name: "PlatformServices", package: "PlatformServices")], linkerSettings: [.linkedFramework("IOSurface"), .linkedFramework("CoreVideo"), .linkedFramework("CoreMedia"), .linkedFramework("Accelerate")]),
        .target(name: "MediaDecodeSession", cSettings: ffmpegCSettings, linkerSettings: ffmpegLinkerSettings),
        .target(name: "MediaDecodeFFmpeg", dependencies: ["MediaDecodeSession", "MediaDecodeTransport"], cSettings: ffmpegCSettings),
        .target(name: "MediaDecodeServer", dependencies: ["MediaDecodeXPC", "MediaDecodeFFmpeg", "MediaDecodeTransport", "HLSPlayback", .product(name: "BoundedMemory", package: "BoundedInflate"), .product(name: "AssetBytes", package: "PlatformMac"), .product(name: "IsolatedXPC", package: "PlatformMac"), .product(name: "PlatformServices", package: "PlatformServices")], exclude: ["Portable"], linkerSettings: [.linkedFramework("CoreImage")]),
        .testTarget(name: "MediaCrashJournalTests", dependencies: ["MediaDecodeValidation"]),
        .testTarget(name: "MediaDecodeSessionTests", dependencies: ["MediaDecodeSession", "MediaDecodeValidation"]),
        .testTarget(name: "MediaDecodeXPCTests", dependencies: ["MediaDecodeXPC", "MediaDecodeValidation", "MediaDecodeServer", "MediaDecodeTransport", .product(name: "BoundedMemory", package: "BoundedInflate"), .product(name: "PlatformMac", package: "PlatformMac"), .product(name: "PlatformServices", package: "PlatformServices")])
    ]
)
}
