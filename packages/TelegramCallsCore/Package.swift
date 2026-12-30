// swift-tools-version:5.9

import PackageDescription
import Foundation

let coreLibraries: [(path: String, name: String)] = [
    ("webrtc/build/webrtc", "mac_framework_objc_static"),
    ("openssl/build/openssl/lib", "ssl"),
    ("openssl/build/openssl/lib", "crypto"),
    ("ffmpeg/build/ffmpeg/lib", "avformat"),
    ("ffmpeg/build/ffmpeg/lib", "avcodec"),
    ("ffmpeg/build/ffmpeg/lib", "swresample"),
    ("ffmpeg/build/ffmpeg/lib", "avutil"),
    ("OpenH264/build/output/lib", "openh264"),
    ("libvpx/build/libvpx/lib", "vpx"),
    ("dav1d/build/dav1d/lib", "dav1d"),
    ("libopus/build/libopus/lib", "opus"),
    ("Mozjpeg/build", "jpeg"),
    ("libwebp/build/libwebp/lib", "webpdemux"),
    ("libwebp/build/libwebp/lib", "webpdecoder"),
    ("libwebp/build/libwebp/lib", "webp"),
    ("libwebp/build/libwebp/lib", "sharpyuv"),
    ("tde2e/build/tde2e/lib", "tde2e"),
    ("tde2e/build/tde2e/lib", "tdutils"),
]
let coreXprojects = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../core-xprojects").standardized
let coreLinkerFlags: [String] = coreLibraries.flatMap { ["-L", coreXprojects.appendingPathComponent($0.path).path, "-l\($0.name)"] }

let tgcalls = coreXprojects.appendingPathComponent("../submodules/tgcalls").standardized.path
let engineHeaders = ["", "tgcalls", "SharedHeaders/webrtc", "SharedHeaders/webrtc/third_party/abseil-cpp", "SharedHeaders/webrtc/third_party/libyuv/include", "SharedHeaders/webrtc/sdk/objc",
                     "SharedHeaders/webrtc/sdk/objc/base", "SharedHeaders/webrtc/sdk/objc/components/video_codec", "SharedHeaders/openssl/include", "SharedHeaders/libopus/include"]
let engineLinks: [LinkerSetting] = [
    .unsafeFlags(coreLinkerFlags + ["-Xlinker", "-ObjC"]),
    .linkedFramework("VideoToolbox"), .linkedFramework("CoreMedia"),
    .linkedFramework("AudioToolbox"), .linkedFramework("CoreAudio"),
    .linkedFramework("AVFoundation"), .linkedFramework("ScreenCaptureKit"),
    .linkedLibrary("z"), .linkedLibrary("bz2"), .linkedLibrary("iconv"), .linkedLibrary("c++"),
]

#if os(macOS)
let isMac = ProcessInfo.processInfo.environment["LOOM_ANDROID_HOST"] == nil
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let isMac = false
let portableOnly = true
#endif
let conferenceHeaders = coreXprojects.appendingPathComponent("../submodules/telegram-ios/third-party/td/td/tde2e").standardized.path
let engine = ProcessInfo.processInfo.environment["TELEGRAM_ENGINE"] ?? ""
let withoutEngine = portableOnly && engine.isEmpty
let linksLibrary = portableOnly && !(isMac && !withoutEngine)
let callsLibrary = portableOnly ? ProcessInfo.processInfo.environment["CLIENT_CALLS_LIBRARY"] ?? "" : ""
let engineDefines = ["WEBRTC_POSIX", "NDEBUG", "RTC_ENABLE_VP9", "RTC_ENABLE_H265", "WEBRTC_WITHOUT_RUST", "ABSL_ALLOCATOR_NOTHROW", "WEBRTC_NON_STATIC_TRACE_EVENT_HANDLERS"]
let mediaHeaders = coreXprojects.appendingPathComponent("../packages/CallsMediaIsolation/include").standardized.path
let engineSettings: [CXXSetting] = [.unsafeFlags((engineHeaders.map { "\(tgcalls)/\($0)" } + [conferenceHeaders, mediaHeaders]).map { "-I" + $0 })] + engineDefines.map { .define($0, to: "1") }
    + [.define("WEBRTC_MAC", to: "1", .when(platforms: [.macOS])), .define("WEBRTC_LINUX", to: "1", .when(platforms: [.linux]))]
let macOnly: [Target.Dependency] = linksLibrary ? [] : [.product(name: "TgVoipWebrtc", package: "TgVoipWebrtc", condition: .when(platforms: [.macOS]))]
let libraryLinks: [LinkerSetting] = [.linkedLibrary("call_engine", .when(platforms: [.macOS, .linux, .windows]))] + (callsLibrary.isEmpty ? [] : [
    .unsafeFlags(["-L" + callsLibrary]), .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", callsLibrary], .when(platforms: [.linux, .macOS])),
])
let engineTargets: [Target] = [
    linksLibrary
        ? .target(name: "CCallEngine", exclude: ["call_audio.cpp", "call_broadcast.cpp", "call_conference.cpp", "call_decoders.cpp", "call_engine.cpp", "call_group.cpp", "call_session.cpp", "call_video.cpp", "darwin"], linkerSettings: libraryLinks)
        : .target(name: "CCallEngine", dependencies: macOnly, cxxSettings: engineSettings, linkerSettings: portableOnly ? engineLinks : []),
    .target(name: "CallEngine", dependencies: ["CCallEngine", .product(name: "CallParts", package: "CallsMediaIsolation"), .product(name: "PlatformServices", package: "PlatformServices")]),
]
let engineModules: [Target.Dependency] = withoutEngine ? [] : portableOnly
    ? ["SwiftSignalKit", "TelegramCore"].map { .product(name: $0, package: "TelegramEngine") }
    : [.product(name: "SharedCore", package: "SharedCore")]

let wholeProducts: [Product] = withoutEngine ? [] : [
    .library(name: "TelegramCallsCore", targets: ["TelegramCallsCore"]),
]
let systemDependencies: [Package.Dependency] = (linksLibrary ? [] : [.package(name: "TgVoipWebrtc", path: "../../submodules/tgcalls")])
    + (portableOnly ? [.package(name: "TelegramEngine", path: engine)] : [.package(name: "PlatformMac", path: "../PlatformMac")])
let wholeDependencies: [Package.Dependency] = withoutEngine ? [] : systemDependencies + [
    .package(name: "SharedCore", path: "../SharedCore"),
    .package(name: "Loom", path: "../Loom"),
    .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"), .package(name: "MediaPlayerCore", path: "../MediaPlayerCore"),
    .package(name: "TelegramTheme", path: "../TelegramTheme"),
    .package(name: "TelegramContext", path: "../TelegramContext"),
    .package(name: "TelegramUtils", path: "../TelegramUtils"),
]
let macOnlyTests: [Target.Dependency] = portableOnly ? [] : [.product(name: "MediaDecodeServer", package: "MediaDecodeXPC"), .product(name: "PlatformMac", package: "PlatformMac")]
let macSettings: [SwiftSetting] = linksLibrary ? [] : [.unsafeFlags(["-Xcc", "-DWEBRTC_MAC=1"])]
let wholeTargets: [Target] = withoutEngine ? [] : [
    .target(name: "CallSessions",
        dependencies: [
            "BroadcastPlayback", "CallEngine", "CallRules", .product(name: "CallParts", package: "CallsMediaIsolation"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "HLSPlayback", package: "HLSPlayback"),
            .product(name: "TelegramContext", package: "TelegramContext"),
        ]),
    .target(name: "TelegramCallsCore",
        dependencies: [
            "BroadcastPlayback", "CallDeviceRouting", "CallEngine", "CallRules", "CallSessions", .product(name: "CallParts", package: "CallsMediaIsolation"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"), .product(name: "MediaPlayerCore", package: "MediaPlayerCore"),
            .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
            .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
            .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
        ] + macOnly,
        path: "Sources/TelegramCallsCore",
        swiftSettings: macSettings),
]
let linkedTests: [Target] = portableOnly && (withoutEngine || callsLibrary.isEmpty) ? [] : [
    .testTarget(name: "CallSessionsTests",
        dependencies: [
            "BroadcastPlayback", "CallEngine", "CallRules", "CallSessions",
            .product(name: "SharedCore", package: "SharedCore"),
        ],
        linkerSettings: portableOnly ? [] : engineLinks),
    .testTarget(name: "TelegramCallsCoreTests",
        dependencies: [
            "TelegramCallsCore",
            .product(name: "SharedCore", package: "SharedCore"), .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"), .product(name: "MediaPlayerCore", package: "MediaPlayerCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "PlatformServices", package: "PlatformServices"),
        ] + macOnlyTests,
        path: "Tests/TelegramCallsCoreTests",
        exclude: portableOnly ? ["DefaultAudioCaptureDeviceTests.swift"] : [],
        swiftSettings: macSettings,
        linkerSettings: portableOnly ? [] : engineLinks),
]
let macTests: [Target] = portableOnly ? [] : [
    .testTarget(name: "CallEngineTests", dependencies: ["CallEngine", .product(name: "PlatformServices", package: "PlatformServices")], linkerSettings: engineLinks),
    .testTarget(name: "CCallEngineTests", dependencies: ["CCallEngine", .product(name: "CCallParts", package: "CallsMediaIsolation"), .product(name: "PartSamples", package: "CallsMediaIsolation")],
        cxxSettings: [.headerSearchPath("../../Sources/CCallEngine")] + engineSettings, linkerSettings: engineLinks),
]

let products: [Product] = [
    .library(name: "CallDeviceRouting", targets: ["CallDeviceRouting"]),
    .library(name: "CallEngine", targets: ["CallEngine"]),
]
let dependencies: [Package.Dependency] = [
    .package(name: "PlatformServices", path: "../PlatformServices"),
    .package(name: "BoundedInflate", path: "../BoundedInflate"),
    .package(name: "CallsMediaIsolation", path: "../CallsMediaIsolation"),
    .package(name: "HLSPlayback", path: "../HLSPlayback"),
    .package(name: "TelegramRust", path: "../TelegramRust"),
]
let targets: [Target] = [
    .target(name: "CallDeviceRouting"),
    .testTarget(name: "CallDeviceRoutingTests", dependencies: ["CallDeviceRouting"]),
    .target(name: "BroadcastPlayback", dependencies: ["CallRules", .product(name: "HLSPlayback", package: "HLSPlayback")]),
    .testTarget(name: "BroadcastPlaybackTests", dependencies: ["BroadcastPlayback", "CallRules"]),
    .target(
        name: "CallRules",
        dependencies: [.product(name: "ContentDigest", package: "BoundedInflate"), .product(name: "TelegramRust", package: "TelegramRust")] + engineModules,
        exclude: withoutEngine ? [
            "CallRemoval.swift", "CallSessionTerminationReason.swift", "CallState.swift", "CallTermination.swift", "ConferenceInvitationFailureBatch.swift", "GroupCallConnection.swift",
            "GroupCallDredWeightsSettling.swift", "GroupCallSpeakers.swift", "GroupCallStateUpdates.swift", "GroupCallTypes.swift", "IncomingRinging.swift", "OpusDredWeightsLoader.swift",
        ] : []),
    .testTarget(
        name: "CallRulesTests",
        dependencies: ["CallRules"] + engineModules,
        exclude: withoutEngine ? [
            "CallRemovalTests.swift", "CallStepTests.swift", "CallTerminationTests.swift", "CallToneTests.swift", "ConferenceInvitationTests.swift", "DredTestDoubles.swift", "GroupCallDredSettingsTests.swift",
            "GroupCallDredWeightsSettlingTests.swift", "GroupCallEngineSelectionTests.swift", "GroupCallSessionStateMachineTests.swift", "GroupCallSpeakersTests.swift", "GroupCallStateUpdatesTests.swift",
            "IncomingRingingTests.swift", "OpusDredWeightsLoaderTests.swift",
        ] : []),
]

let package = Package(
    name: "TelegramCallsCore",
    platforms: [.macOS(.v10_13)],
    products: products + wholeProducts,
    dependencies: dependencies + wholeDependencies,
    targets: targets + engineTargets + wholeTargets + linkedTests + macTests,
    cxxLanguageStandard: .cxx20
)

#if !os(macOS)
if !callsLibrary.isEmpty {
    package.dependencies += [.package(name: "PlatformIsolation", path: "../PlatformIsolation")]
    package.targets += [
        .executableTarget(name: "CallEngineTestHelper", dependencies: [.product(name: "CallMediaServer", package: "CallsMediaIsolation"), .product(name: "CallParts", package: "CallsMediaIsolation")], path: "Tests/CallEngineTestHelper"),
        .testTarget(name: "CallEngineTests", dependencies: [
            "CallEngine", "CallEngineTestHelper", .product(name: "CallParts", package: "CallsMediaIsolation"), .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "IsolatedProcess", package: "PlatformIsolation"), .product(name: "IsolatedServiceChecks", package: "PlatformIsolation"),
        ]),
    ]
}
#endif
