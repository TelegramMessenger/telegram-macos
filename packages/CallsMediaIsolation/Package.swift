// swift-tools-version:5.5
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../..").standardized.path
let headers = ["submodules/tg_owt/deps/libyuv", "submodules/tg_owt/deps/libsrtp", "submodules/tg_owt/src", "submodules/tg_owt/deps/abseil-cpp", "core-xprojects/libopus/build/libopus/include/opus", "core-xprojects/libopus/build/libopus/webrtc"]
let webrtcDefines: KeyValuePairs<String, String> = [
    "WEBRTC_POSIX": "1",
    "WEBRTC_MAC": "1",
    "NDEBUG": "1",
    "HAVE_SCTP": "1",
    "ABSL_ALLOCATOR_NOTHROW": "1",
    "DYNAMIC_ANNOTATIONS_ENABLED": "0",
    "WEBRTC_ENABLE_PROTOBUF": "0",
    "WEBRTC_APM_DEBUG_DUMP": "0",
    "WEBRTC_USE_BUILTIN_ISAC_FLOAT": "1",
    "WEBRTC_OPUS_VARIABLE_COMPLEXITY": "0",
    "WEBRTC_OPUS_SUPPORT_120MS_PTIME": "1",
    "WEBRTC_INCLUDE_INTERNAL_AUDIO_DEVICE": "1",
    "WEBRTC_USE_H264": "1",
    "WEBRTC_LIBRARY_IMPL": "1",
    "WEBRTC_NON_STATIC_TRACE_EVENT_HANDLERS": "1",
    "WEBRTC_HAVE_DCSCTP": "1",
    "WEBRTC_HAVE_SCTP": "1",
    "WEBRTC_WITHOUT_RUST": "1",
    "NO_MAIN_THREAD_WRAPPING": "1",
    "HAVE_WEBRTC_VIDEO": "1",
    "RTC_ENABLE_H265": "1",
    "RTC_ENABLE_VP9": "1",
    "RTC_DISABLE_TRACE_EVENTS": "1",
    "BWE_TEST_LOGGING_COMPILE_TIME_ENABLE": "0",
    "HAVE_NETINET_IN_H": "1"
]
let settings: [CXXSetting] = [.unsafeFlags(headers.flatMap { ["-I", root + "/" + $0] })] + webrtcDefines.map { .define($0.key, to: $0.value) }

#if os(macOS)
let isMac = true
let isPortable = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let isMac = false
let isPortable = true
#endif
let services = Target.Dependency.product(name: "PlatformServices", package: "PlatformServices")
let projects = root + "/core-xprojects/"
let libraries = ["ffmpeg/build/ffmpeg/lib", "libopus/build/libopus/lib", "dav1d/build/dav1d/lib", "libvpx/build/libvpx/lib"].flatMap { ["-L", projects + $0] }

let noProducts: [Product] = []
let noTargets: [Target] = []

#if arch(arm64)
let processor = "arm64"
#else
let processor = "x64"
#endif

let package = Package(
    name: "CallsMediaIsolation",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "CallParts", targets: ["CallParts"])] + (isMac ? [.library(name: "CallsRemoteVideoClient", targets: ["CallsRemoteVideoClient"])] : noProducts) + (isPortable ? noProducts : [
        .library(name: "CallPartsServer", targets: ["CallPartsServer"]),
        .library(name: "CCallParts", targets: ["CCallParts"]),
        .library(name: "PartSamples", targets: ["PartSamples"]),
    ]),
    dependencies: [.package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramRust", path: "../TelegramRust")] + (isPortable ? [] : [.package(name: "PlatformMac", path: "../PlatformMac")]),
    targets: [
        .target(name: "CallParts", dependencies: [services, .product(name: "TelegramRust", package: "TelegramRust")]),
    ] + (isMac ? [
        .target(name: "CallsRemoteVideoClient", path: ".", sources: ["audio/MailboxTransport.cpp", "audio/Mixer.cpp", "audio/Playout.cpp", "audio/Proxy.cpp", "audio/XpcTransport.mm", "remote/Proxy.cpp", "remote/XpcTransport.mm", "src/CallsMediaTransport.mm"], publicHeadersPath: "include", cxxSettings: settings, linkerSettings: [.linkedFramework("IOSurface"), .linkedFramework("Foundation")]),
    ] : noTargets) + (isPortable ? noTargets : [
        .target(name: "CCallParts", cxxSettings: [.unsafeFlags(["-I", projects + "ffmpeg/build/ffmpeg/include"])], linkerSettings: [
            .unsafeFlags(libraries), .linkedLibrary("avformat"), .linkedLibrary("avcodec"), .linkedLibrary("swresample"), .linkedLibrary("avutil"), .linkedLibrary("opus"), .linkedLibrary("dav1d"), .linkedLibrary("vpx"),
            .linkedLibrary("z"), .linkedLibrary("bz2"), .linkedLibrary("iconv"), .linkedLibrary("c++"),
            .linkedFramework("VideoToolbox"), .linkedFramework("AudioToolbox"), .linkedFramework("CoreMedia"), .linkedFramework("CoreVideo"), .linkedFramework("Security"),
        ]),
        .target(name: "CallPartsServer", dependencies: ["CallParts", "CCallParts", .product(name: "IsolatedXPC", package: "PlatformMac"), services]),
        .testTarget(name: "CallPartsTests", dependencies: ["CallParts", "CallPartsServer", "PartSamples", services], path: "tests/CallPartsTests"),
        .target(name: "PartSamples", path: "tests/PartSamples", cxxSettings: [.unsafeFlags(["-I", projects + "libopus/build/libopus/include"])], linkerSettings: [.unsafeFlags(libraries), .linkedLibrary("opus"), .linkedLibrary("c++"), .linkedFramework("AVFoundation")]),
    ]),
    cxxLanguageStandard: .cxx20
)

#if !os(macOS)
let process = Target.Dependency.product(name: "IsolatedProcess", package: "PlatformIsolation")
package.dependencies += [.package(name: "PlatformIsolation", path: "../PlatformIsolation")]
if let calls = ProcessInfo.processInfo.environment["CLIENT_CALLS_LIBRARY"], !calls.isEmpty {
    package.products += [.library(name: "CallMediaServer", targets: ["CallMediaServer"]), .executable(name: "CallAudioService", targets: ["CallAudioService"]), .executable(name: "CallVideoService", targets: ["CallVideoService"])]
    package.targets += [
        .target(name: "CCallMedia", exclude: ["call_media.cpp"], linkerSettings: [.linkedLibrary("call_media"), .unsafeFlags(["-L" + calls]), .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", calls], .when(platforms: [.linux]))]),
        .target(name: "CallMediaServer", dependencies: ["CallParts", "CCallMedia", process, services]),
        .executableTarget(name: "CallAudioService", dependencies: ["CallMediaServer", "CallParts"]),
        .executableTarget(name: "CallVideoService", dependencies: ["CallMediaServer", "CallParts"]),
    ]
}
if let ffmpeg = [processor].map({ projects + "ffmpeg/build/" + $0 }).first(where: { FileManager.default.fileExists(atPath: $0 + "/include/libavformat/avformat.h") }) {
    package.products += [.executable(name: "CallPartsService", targets: ["CallPartsService"])]
    package.targets += [
        .target(name: "CCallParts", cxxSettings: [.unsafeFlags(["-I" + ffmpeg + "/include"])], linkerSettings: [.unsafeFlags(["-L" + ffmpeg + "/lib"])] + ["avformat", "avcodec", "swresample", "avutil", "vpx", "opus", "dav1d", "openh264"].map { .linkedLibrary($0) }
            + ["z", "m"].map { .linkedLibrary($0, .when(platforms: [.linux])) } + ["bcrypt", "ws2_32"].map { .linkedLibrary($0, .when(platforms: [.windows])) }),
        .target(name: "CallPartsServer", dependencies: ["CallParts", "CCallParts", process, services]),
        .executableTarget(name: "CallPartsService", dependencies: ["CallPartsServer"]),
        .testTarget(name: "CallPartsProcessTests", dependencies: ["CallParts", "CallPartsServer", "CallPartsService", process, services, .product(name: "IsolatedServiceChecks", package: "PlatformIsolation")], path: "tests/CallPartsProcessTests")
    ]
}
#endif
