// swift-tools-version:5.5
import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
let macPackages: [Package.Dependency] = [.package(name: "PlatformMac", path: "../PlatformMac")]
let macFrames: [Target.Dependency] = ["IsolatedBulk", "MacVideoPixels"].map { .product(name: $0, package: "PlatformMac", condition: .when(platforms: [.macOS])) }
#else
let portableOnly = true
let macPackages: [Package.Dependency] = []
let macFrames: [Target.Dependency] = []
#endif

#if arch(arm64)
let processor = "arm64"
#else
let processor = "x64"
#endif

let package: Package
if portableOnly {
let ffmpeg = !macFrames.isEmpty ? nil : [processor].map { URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../core-xprojects/ffmpeg/build/" + $0).standardized.path }.first { FileManager.default.fileExists(atPath: $0 + "/include/libavformat/avformat.h") }
let platform = Target.Dependency.product(name: "PlatformServices", package: "PlatformServices"), process = Target.Dependency.product(name: "IsolatedProcess", package: "PlatformIsolation")
let macSources = ["MacMediaDecoder.swift", "MediaDecodeImages.swift", "MediaDecodeService.swift", "MediaDecodeThumbnail.swift"]
let server = Target.target(name: "MediaDecodeServer", dependencies: ["MediaDecodeValidation", "MediaDecodeXPC", .product(name: "BoundedMemory", package: "BoundedInflate"), platform, .product(name: "TelegramRust", package: "TelegramRust")],
    exclude: macSources + ["H264Units.swift", "MediaDecodeHelperCore.swift", "MediaDecodeHelperStream.swift", "MediaDecodeTimingProbe.swift", "MediaEncodeHelperStream.swift", "Portable"], swiftSettings: [.define("LOOM_PORTABLE")])
package = Package(
    name: "MediaDecodeXPC",
    products: [.library(name: "MediaDecodeXPC", targets: ["MediaDecodeXPC"])],
    dependencies: ["BoundedInflate", "PlatformServices", "TelegramRust"].map { .package(name: $0, path: "../" + $0) } + macPackages,
    targets: [
        .target(name: "MediaDecodeValidation", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
        .target(name: "MediaDecodeXPC", dependencies: ["MediaDecodeValidation", .product(name: "TelegramRust", package: "TelegramRust"), .product(name: "ContentDigest", package: "BoundedInflate"), platform] + macFrames),
        server,
        .testTarget(name: "MediaCrashJournalTests", dependencies: ["MediaDecodeValidation"]),
        .testTarget(name: "MediaDecodeXPCTests", dependencies: ["MediaDecodeXPC", "MediaDecodeValidation", "MediaDecodeServer", platform] + macFrames, exclude: [
            "MediaDecodeAdmissionTests.swift", "MediaDecodeAudioTests.swift", "MediaDecodeClientTests.swift", "MediaDecodeHelperTests.swift",
            "MediaDecodePixelTests.swift", "MediaDecodeThumbnailTests.swift", "MediaDecodeValidationTests.swift", "MediaDecodeVideoColorTests.swift", "Support.swift", "PortableMediaTests.swift"
        ])
    ]
)
if let ffmpeg = ffmpeg {
    let services = ["MediaDecodeService", "MediaDecodeStandbyService"], checks = Target.Dependency.product(name: "IsolatedServiceChecks", package: "PlatformIsolation")
    server.exclude = macSources
    server.dependencies += ["MediaDecodeSession", "HLSPlayback", process]
    package.dependencies += ["HLSPlayback", "PlatformIsolation"].map { .package(name: $0, path: "../" + $0) }
    package.products += services.map { .executable(name: $0, targets: [$0]) }
    let search: LinkerSetting = .unsafeFlags(["-L" + ffmpeg + "/lib"]), everywhere: [LinkerSetting] = ["avformat", "avcodec", "swresample", "avutil", "vpx", "opus", "dav1d", "openh264"].map { .linkedLibrary($0) }
    let onLinux: [LinkerSetting] = ["z", "stdc++", "m"].map { .linkedLibrary($0, .when(platforms: [.linux])) }, onWindows: [LinkerSetting] = ["bcrypt", "ws2_32"].map { .linkedLibrary($0, .when(platforms: [.windows])) }
    let tested: [Target.Dependency] = ["MediaDecodeSession", "MediaDecodeValidation", "MediaDecodeServer", "MediaDecodeXPC", platform, process, checks, .product(name: "BoundedMemory", package: "BoundedInflate")], helpers: [Target.Dependency] = services.map { .target(name: $0) }
    package.targets += services.map { .executableTarget(name: $0, dependencies: ["MediaDecodeServer"]) }
    package.targets.append(.target(name: "MediaDecodeSession", cSettings: [.unsafeFlags(["-I" + ffmpeg + "/include"])], linkerSettings: [search] + everywhere + onLinux + onWindows))
    package.targets.append(.testTarget(name: "MediaDecodeSessionTests", dependencies: tested + helpers, exclude: ["media"]))
}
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
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "TelegramRust", path: "../TelegramRust")
    ],
    targets: [
        .target(name: "MediaDecodeValidation", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
        .target(name: "MediaDecodeTransport", linkerSettings: [.linkedFramework("CoreFoundation"), .linkedFramework("Foundation")]),
        .target(name: "MediaDecodeXPC", dependencies: ["MediaDecodeValidation", .product(name: "TelegramRust", package: "TelegramRust"), .product(name: "ContentDigest", package: "BoundedInflate"), .product(name: "IsolatedBulk", package: "PlatformMac", condition: mac), .product(name: "MacVideoPixels", package: "PlatformMac", condition: mac), .product(name: "PlatformServices", package: "PlatformServices")]),
        .target(name: "MediaDecodeSession", cSettings: ffmpegCSettings, linkerSettings: ffmpegLinkerSettings),
        .target(name: "MediaDecodeFFmpeg", dependencies: ["MediaDecodeSession", "MediaDecodeTransport"], cSettings: ffmpegCSettings),
        .target(name: "MediaDecodeServer", dependencies: ["MediaDecodeXPC", "MediaDecodeValidation", "MediaDecodeFFmpeg", "MediaDecodeSession", "MediaDecodeTransport", "HLSPlayback", .product(name: "BoundedMemory", package: "BoundedInflate"), .product(name: "TelegramRust", package: "TelegramRust"), .product(name: "AssetBytes", package: "PlatformMac"), .product(name: "IsolatedXPC", package: "PlatformMac"), .product(name: "MacVideoPixels", package: "PlatformMac"), .product(name: "PlatformServices", package: "PlatformServices")], exclude: ["Portable"]),
        .testTarget(name: "MediaCrashJournalTests", dependencies: ["MediaDecodeValidation"]),
        .testTarget(name: "MediaDecodeSessionTests", dependencies: ["MediaDecodeSession", "MediaDecodeValidation", .product(name: "BoundedMemory", package: "BoundedInflate")], exclude: ["media", "MediaDecodeEditingTests.swift", "MediaDecodeFilesTests.swift", "MediaDecodeFilmTests.swift", "MediaDecodeHelperTestCase.swift", "MediaDecodeProcessTests.swift", "MediaEncodeTests.swift", "PortableMediaThumbnailTests.swift"]),
        .testTarget(name: "MediaDecodeXPCTests", dependencies: ["MediaDecodeXPC", "MediaDecodeValidation", "MediaDecodeServer", "MediaDecodeTransport", .product(name: "BoundedMemory", package: "BoundedInflate"), .product(name: "MacPixels", package: "PlatformMac"), .product(name: "MacVideoPixels", package: "PlatformMac"), .product(name: "PlatformMac", package: "PlatformMac"), .product(name: "PlatformServices", package: "PlatformServices")])
    ]
)
}
