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
let environment = ProcessInfo.processInfo.environment, playbackLibrary = environment["MEDIA_PLAYBACK_LIBRARY"]
#if os(Linux)
let hasFFmpeg = environment["MEDIA_DECODE_FFMPEG"] == "1"
#else
let hasFFmpeg = false
#endif
#if os(Windows)
let playbackLink: [LinkerSetting] = [.unsafeFlags(["-L" + (playbackLibrary ?? "")])] + ["media_playback", "ws2_32", "userenv", "ntdll", "bcrypt", "advapi32"].map { .linkedLibrary($0) }
#else
let playbackLink: [LinkerSetting] = [.unsafeFlags([(playbackLibrary ?? "") + "/libmedia_playback.a"]), .linkedLibrary("stdc++")]
#endif
let platform = Target.Dependency.product(name: "PlatformServices", package: "PlatformServices"), process = Target.Dependency.product(name: "IsolatedProcess", package: "PlatformIsolation")
let checks = Target.Dependency.product(name: "IsolatedServiceChecks", package: "PlatformIsolation")
let macSources = ["MediaDecodeHelperStream.swift", "MediaDecodeImages.swift", "MediaDecodeService.swift", "MediaDecodeThumbnail.swift", "MediaDecodeTimingProbe.swift"]
let server = Target.target(name: "MediaDecodeServer", dependencies: ["MediaDecodeValidation", "MediaDecodeXPC", .product(name: "BoundedMemory", package: "BoundedInflate")],
    exclude: macSources + ["Portable"], swiftSettings: [.define("LOOM_PORTABLE")])
package = Package(
    name: "MediaDecodeXPC",
    products: ["MediaDecodeXPC", "MediaPlayback"].map { .library(name: $0, targets: [$0]) },
    dependencies: ["BoundedInflate", "PlatformServices"].map { .package(name: $0, path: "../" + $0) },
    targets: [
        .target(name: "MediaDecodeValidation"),
        .target(name: "MediaDecodeXPC", dependencies: ["MediaDecodeValidation", .product(name: "ContentDigest", package: "BoundedInflate"), platform]),
        server,
        .target(name: "MediaPlayback", dependencies: [platform]),
        .testTarget(name: "MediaPlaybackTests", dependencies: ["MediaPlayback", platform]),
        .testTarget(name: "MediaCrashJournalTests", dependencies: ["MediaDecodeValidation"]),
        .testTarget(name: "MediaDecodeXPCTests", dependencies: ["MediaDecodeXPC", "MediaDecodeValidation", "MediaDecodeServer", platform], exclude: [
            "MediaDecodeAdmissionTests.swift", "MediaDecodeAudioTests.swift", "MediaDecodeClientTests.swift", "MediaDecodeHelperTests.swift",
            "MediaDecodePixelTests.swift", "MediaDecodeThumbnailTests.swift", "MediaDecodeValidationTests.swift", "MediaDecodeVideoColorTests.swift", "Support.swift", "PortableMediaTests.swift"
        ])
    ]
)
if playbackLibrary != nil || hasFFmpeg { package.dependencies.append(.package(name: "PlatformIsolation", path: "../PlatformIsolation")) }
if playbackLibrary != nil {
    package.products.append(.executable(name: "MediaPlaybackHelper", targets: ["MediaPlaybackHelper"]))
    package.targets += [.target(name: "MediaPlaybackNative", linkerSettings: playbackLink), .executableTarget(name: "MediaPlaybackHelper", dependencies: ["MediaPlayback", "MediaPlaybackNative", platform, process])]
    package.targets.first { $0.name == "MediaPlaybackTests" }?.dependencies += ["MediaPlaybackHelper", process, checks]
}
if playbackLibrary != nil || hasFFmpeg {
    let services = ["MediaDecodeService", "MediaDecodeStandbyService"]
    package.products += services.map { .executable(name: $0, targets: [$0]) }
    package.targets += services.map { .executableTarget(name: $0, dependencies: ["MediaDecodeServer"]) }
}
if playbackLibrary != nil && !hasFFmpeg {
    server.exclude = macSources + ["Portable/FFmpegMediaDecoder.swift", "Portable/PortableMediaProbe.swift"]
    server.dependencies += ["MediaPlaybackNative", platform, process]
    package.targets.append(.testTarget(name: "MediaDecodeFilmTests", dependencies: [
        "MediaDecodeServer", "MediaDecodeService", "MediaDecodeStandbyService", "MediaDecodeValidation", "MediaDecodeXPC", platform, process, checks
    ]))
}
#if os(Linux)
if hasFFmpeg {
    server.exclude = macSources + ["Portable/PlaybackMediaDecoder.swift"]
    server.dependencies += ["MediaDecodeSession", "HLSPlayback", platform, process]
    package.dependencies.append(.package(path: "../HLSPlayback"))
    package.targets += [
        .target(name: "MediaDecodeSession", linkerSettings: ["avformat", "avcodec", "swresample", "avutil"].map { .linkedLibrary($0) }),
        .testTarget(name: "MediaDecodeSessionTests", dependencies: ["MediaDecodeSession", "MediaDecodeValidation", "MediaDecodeServer", "MediaDecodeXPC", platform, process] + services.map { .target(name: $0) })
    ]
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
        .package(name: "PlatformServices", path: "../PlatformServices")
    ],
    targets: [
        .target(name: "MediaDecodeValidation"),
        .target(name: "MediaDecodeTransport", linkerSettings: [.linkedFramework("CoreFoundation"), .linkedFramework("Foundation")]),
        .target(name: "MediaDecodeXPC", dependencies: ["MediaDecodeValidation", .product(name: "ContentDigest", package: "BoundedInflate"), .product(name: "IsolatedBulk", package: "PlatformMac", condition: mac), .product(name: "MacVideoPixels", package: "PlatformMac", condition: mac), .product(name: "PlatformServices", package: "PlatformServices")]),
        .target(name: "MediaDecodeSession", cSettings: ffmpegCSettings, linkerSettings: ffmpegLinkerSettings),
        .target(name: "MediaDecodeFFmpeg", dependencies: ["MediaDecodeSession", "MediaDecodeTransport"], cSettings: ffmpegCSettings),
        .target(name: "MediaDecodeServer", dependencies: ["MediaDecodeXPC", "MediaDecodeValidation", "MediaDecodeFFmpeg", "MediaDecodeTransport", "HLSPlayback", .product(name: "BoundedMemory", package: "BoundedInflate"), .product(name: "AssetBytes", package: "PlatformMac"), .product(name: "IsolatedXPC", package: "PlatformMac"), .product(name: "MacVideoPixels", package: "PlatformMac"), .product(name: "PlatformServices", package: "PlatformServices")], exclude: ["Portable"]),
        .testTarget(name: "MediaCrashJournalTests", dependencies: ["MediaDecodeValidation"]),
        .testTarget(name: "MediaDecodeSessionTests", dependencies: ["MediaDecodeSession", "MediaDecodeValidation"]),
        .testTarget(name: "MediaDecodeXPCTests", dependencies: ["MediaDecodeXPC", "MediaDecodeValidation", "MediaDecodeServer", "MediaDecodeTransport", .product(name: "BoundedMemory", package: "BoundedInflate"), .product(name: "MacPixels", package: "PlatformMac"), .product(name: "MacVideoPixels", package: "PlatformMac"), .product(name: "PlatformMac", package: "PlatformMac"), .product(name: "PlatformServices", package: "PlatformServices")])
    ]
)
}
