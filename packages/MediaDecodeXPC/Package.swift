// swift-tools-version:5.5
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let libraries = ["FFmpeg/build/ffmpeg/lib", "libvpx/build/libvpx/lib", "libopus/build/libopus/lib", "dav1d/build/dav1d/lib"]

let faultSettings: [CSetting] = ProcessInfo.processInfo.environment["MEDIA_LAB_FAULT_INJECTION"] == "1" ? [.define("MEDIA_DECODE_LAB_FAULTS")] : []

let baselinePath = ProcessInfo.processInfo.environment["MEDIA_LAB_BASELINE_PACKAGE"]
let baselineDependencies: [Package.Dependency] = baselinePath.map { [.package(name: "MediaLabBeta", path: $0)] } ?? []
let baselineTargets: [Target.Dependency] = baselinePath == nil ? [] : [.product(name: "MediaLabBeta", package: "MediaLabBeta"), .product(name: "MediaLabBetaExport", package: "MediaLabBeta"), .product(name: "MediaLabPostbox", package: "MediaLabBeta")]

let ffmpegIncludeFlag: String = "-I" + root.appendingPathComponent("core-xprojects/FFmpeg/build/ffmpeg/include").path
let ffmpegCSettings: [CSetting] = [CSetting.unsafeFlags([ffmpegIncludeFlag])] + faultSettings
let ffmpegLibraryFlags: [String] = libraries.map { (library: String) -> String in "-L" + root.appendingPathComponent("core-xprojects/" + library).path }
let ffmpegLibraryNames: [String] = ["avformat", "avcodec", "avutil", "swresample", "vpx", "opus", "dav1d", "z", "bz2", "iconv"]
let ffmpegFrameworkNames: [String] = ["CoreVideo", "CoreMedia", "VideoToolbox", "AudioToolbox", "Accelerate", "CoreFoundation", "IOSurface"]
var ffmpegLinkerSettings: [LinkerSetting] = [LinkerSetting.unsafeFlags(ffmpegLibraryFlags)]
ffmpegLinkerSettings += ffmpegLibraryNames.map { (name: String) -> LinkerSetting in LinkerSetting.linkedLibrary(name) }
ffmpegLinkerSettings += ffmpegFrameworkNames.map { (name: String) -> LinkerSetting in LinkerSetting.linkedFramework(name) }

let package = Package(
    name: "MediaDecodeXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MediaDecodeXPC", targets: ["MediaDecodeXPC"]),
        .library(name: "MediaDecodeServer", targets: ["MediaDecodeServer"]),
        .executable(name: "MediaDecodeServiceRunner", targets: ["MediaDecodeServiceRunner"]),
        .executable(name: "MediaDecodeLab", targets: ["MediaDecodeLab"])
    ],
    dependencies: [.package(path: "../HLSPlayback")] + baselineDependencies,
    targets: [
        .target(name: "MediaDecodeTransport"),
        .target(name: "MediaDecodeXPC", dependencies: ["MediaDecodeTransport"], linkerSettings: [.linkedFramework("IOSurface"), .linkedFramework("CoreVideo"), .linkedFramework("CoreMedia"), .linkedFramework("Accelerate"), .linkedFramework("CoreImage"), .linkedFramework("VideoToolbox")]),
        .target(name: "MediaDecodeFFmpeg", cSettings: ffmpegCSettings, linkerSettings: ffmpegLinkerSettings),
        .target(name: "MediaDecodeServer", dependencies: ["MediaDecodeXPC", "MediaDecodeFFmpeg", "MediaDecodeTransport", "HLSPlayback"], linkerSettings: [.linkedFramework("Security"), .linkedFramework("CoreImage")]),
        .executableTarget(name: "MediaDecodeLab", dependencies: ["MediaDecodeXPC", "MediaDecodeServer", "MediaDecodeFFmpeg"] + baselineTargets),
        .executableTarget(name: "MediaDecodeServiceRunner", dependencies: ["MediaDecodeServer"], swiftSettings: [.unsafeFlags(["-Xfrontend", "-disable-reflection-metadata"])]),
        .testTarget(name: "MediaDecodeXPCTests", dependencies: ["MediaDecodeXPC", "MediaDecodeServer", "MediaDecodeTransport"])
    ]
)
