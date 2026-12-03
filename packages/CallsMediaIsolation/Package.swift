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

let package = Package(
    name: "CallsMediaIsolation",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "CallsRemoteVideoClient", targets: ["CallsRemoteVideoClient"])],
    targets: [
        .target(name: "CallsRemoteVideoClient", path: ".", sources: ["audio/Playout.mm", "audio/Mixer.mm", "audio/Proxy.mm", "audio/XpcTransport.mm", "remote/Proxy.mm", "remote/XpcTransport.mm", "src/CallsMediaTransport.mm"], publicHeadersPath: "include", cxxSettings: settings, linkerSettings: [.linkedFramework("IOSurface"), .linkedFramework("CoreVideo"), .linkedFramework("Foundation")])
    ],
    cxxLanguageStandard: .cxx20
)
