// swift-tools-version:5.5
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../..").standardized.path
let headers = ["submodules/tg_owt/src", "submodules/tg_owt/src/third_party/abseil-cpp", "core-xprojects/libopus/build/libopus/include/opus"]
let settings: [CXXSetting] = [.unsafeFlags(headers.flatMap { ["-I", root + "/" + $0] }), .define("WEBRTC_POSIX", to: "1"), .define("WEBRTC_MAC", to: "1"), .define("NDEBUG", to: "1"), .define("RTC_ENABLE_VP9", to: "1")]

let package = Package(
    name: "CallsMediaIsolation",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "CallsRemoteVideoClient", targets: ["CallsRemoteVideoClient"])],
    targets: [
        .target(name: "CallsRemoteVideoClient", path: ".", sources: ["audio/Playout.mm", "audio/Mixer.mm", "audio/Proxy.mm", "audio/XpcTransport.mm", "remote/Proxy.mm", "remote/XpcTransport.mm", "src/CallsMediaTransport.mm"], publicHeadersPath: "include", cxxSettings: settings, linkerSettings: [.linkedFramework("IOSurface"), .linkedFramework("CoreVideo"), .linkedFramework("Foundation")])
    ],
    cxxLanguageStandard: .cxx20
)
