// swift-tools-version:5.5
import PackageDescription
import Foundation

#if os(Windows)
let package = Package(
    name: "MediaDecodeXPC",
    products: [.library(name: "MediaDecodeXPC", targets: ["MediaDecodeXPC"])],
    targets: [
        .target(name: "MediaDecodeValidation"),
        .target(name: "MediaDecodeXPC", dependencies: ["MediaDecodeValidation"], exclude: [
            "MediaDecodeClient.swift", "MediaDecodeFailurePolicy.swift",
            "MediaDecodeImages.swift", "MediaDecodeMetadata.swift", "MediaDecodePixels.swift",
            "MediaDecodeProtocol.swift", "MediaDecodeStandby.swift"
        ]),
        .target(name: "MediaDecodeServer", exclude: [
            "MediaDecodeAssetReader.swift", "MediaDecodeMetadataProbe.swift", "MediaDecodeResources.swift",
            "MediaDecodeService.swift", "MediaDecodeThumbnail.swift",
            "MediaDecodeTimingProbe.swift", "MediaDecodeWatchdog.swift"
        ]),
        .testTarget(name: "MediaCrashJournalTests", dependencies: ["MediaDecodeValidation"]),
        .testTarget(name: "MediaDecodeXPCTests", dependencies: ["MediaDecodeXPC", "MediaDecodeServer"], exclude: [
            "MediaDecodeAdmissionTests.swift", "MediaDecodeAssetTests.swift", "MediaDecodeAudioTests.swift",
            "MediaDecodeBoardTests.swift", "MediaDecodeCancellationTests.swift", "MediaDecodeClientTests.swift",
            "MediaDecodeThumbnailTests.swift", "MediaDecodeValidationTests.swift", "MediaDecodeVideoColorTests.swift",
            "MediaDecodeWatchdogTests.swift", "Support.swift"
        ])
    ]
)
#else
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

let package = Package(
    name: "MediaDecodeXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MediaDecodeXPC", targets: ["MediaDecodeXPC"]),
        .library(name: "MediaDecodeServer", targets: ["MediaDecodeServer"]),
        .executable(name: "MediaDecodeServiceRunner", targets: ["MediaDecodeServiceRunner"])
    ],
    dependencies: [
        .package(path: "../HLSPlayback"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "PlatformMac", path: "../PlatformMac")
    ],
    targets: [
        .target(name: "MediaDecodeValidation"),
        .target(name: "MediaDecodeTransport", dependencies: [.product(name: "BoundedMemory", package: "BoundedInflate")], linkerSettings: [.linkedFramework("IOSurface"), .linkedFramework("CoreFoundation"), .linkedFramework("CoreVideo"), .linkedFramework("CoreGraphics"), .linkedFramework("Accelerate"), .linkedFramework("Foundation")]),
        .target(name: "MediaDecodeXPC", dependencies: ["MediaDecodeValidation", "MediaDecodeTransport", .product(name: "BoundedMemory", package: "BoundedInflate"), .product(name: "ContentDigest", package: "BoundedInflate")], linkerSettings: [.linkedFramework("IOSurface"), .linkedFramework("CoreVideo"), .linkedFramework("CoreMedia"), .linkedFramework("Accelerate"), .linkedFramework("CoreImage"), .linkedFramework("VideoToolbox")]),
        .target(name: "MediaDecodeSession", cSettings: ffmpegCSettings, linkerSettings: ffmpegLinkerSettings),
        .target(name: "MediaDecodeFFmpeg", dependencies: ["MediaDecodeSession", "MediaDecodeTransport"], cSettings: ffmpegCSettings),
        .target(name: "MediaDecodeServer", dependencies: ["MediaDecodeXPC", "MediaDecodeFFmpeg", "MediaDecodeTransport", "HLSPlayback", .product(name: "BoundedMemory", package: "BoundedInflate"), .product(name: "ServiceSandbox", package: "PlatformMac"), .product(name: "IsolatedXPC", package: "PlatformMac")], linkerSettings: [.linkedFramework("CoreImage")]),
        .executableTarget(name: "MediaDecodeServiceRunner", dependencies: ["MediaDecodeServer"], swiftSettings: [.unsafeFlags(["-Xfrontend", "-disable-reflection-metadata"])]),
        .testTarget(name: "MediaCrashJournalTests", dependencies: ["MediaDecodeValidation"]),
        .testTarget(name: "MediaDecodeSessionTests", dependencies: ["MediaDecodeSession", "MediaDecodeValidation"]),
        .testTarget(name: "MediaDecodeXPCTests", dependencies: ["MediaDecodeXPC", "MediaDecodeServer", "MediaDecodeTransport", .product(name: "BoundedMemory", package: "BoundedInflate")])
    ]
)
#endif
