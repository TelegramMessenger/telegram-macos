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
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let conferenceHeaders = coreXprojects.appendingPathComponent("../submodules/telegram-ios/third-party/td/td/tde2e").standardized.path
let hasEngine = !portableOnly || FileManager.default.fileExists(atPath: tgcalls + "/tgcalls/Instance.h")
let engineDefines = ["WEBRTC_POSIX", "NDEBUG", "RTC_ENABLE_VP9", "RTC_ENABLE_H265", "WEBRTC_WITHOUT_RUST", "ABSL_ALLOCATOR_NOTHROW", "WEBRTC_NON_STATIC_TRACE_EVENT_HANDLERS"]
let engineSettings: [CXXSetting] = [.unsafeFlags((engineHeaders.map { "\(tgcalls)/\($0)" } + [conferenceHeaders]).map { "-I" + $0 })] + engineDefines.map { .define($0, to: "1") }
    + [.define("WEBRTC_MAC", to: "1", .when(platforms: [.macOS])), .define("WEBRTC_LINUX", to: "1", .when(platforms: [.linux]))]
let engineProducts: [Product] = hasEngine ? [.library(name: "CallEngine", targets: ["CallEngine"])] : []
let engineTargets: [Target] = hasEngine ? [
    .target(name: "CCallEngine",
        dependencies: portableOnly ? [] : [.product(name: "TgVoipWebrtc", package: "TgVoipWebrtc", condition: .when(platforms: [.macOS]))],
        cxxSettings: engineSettings),
    .target(name: "CallEngine", dependencies: ["CCallEngine", .product(name: "CallParts", package: "CallsMediaIsolation"), .product(name: "PlatformServices", package: "PlatformServices")]),
] : []
let engine = ProcessInfo.processInfo.environment["TELEGRAM_ENGINE"] ?? ""
let withoutEngine = portableOnly && engine.isEmpty
let engineModules: [Target.Dependency] = withoutEngine ? [] : portableOnly
    ? ["Postbox", "SwiftSignalKit", "TelegramCore"].map { .product(name: $0, package: "TelegramEngine") }
    : [.product(name: "SharedCore", package: "SharedCore")]

let products: [Product] = [
        .library(name: "CallDeviceRouting", targets: ["CallDeviceRouting"]),
    ] + engineProducts + (portableOnly ? [] : [
        .library(name: "TelegramCallsCore", targets: ["TelegramCallsCore"]),
    ])

let dependencies: [Package.Dependency] = [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "CallsMediaIsolation", path: "../CallsMediaIsolation"),
    ]

let others: [Package.Dependency] = portableOnly ? (withoutEngine ? [] : [.package(name: "TelegramEngine", path: engine)]) : [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TgVoipWebrtc", path: "../../submodules/tgcalls"),
        .package(name: "Loom", path: "../Loom"), .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "BroadcastPlayback", path: "../BroadcastPlayback"), .package(name: "HLSPlayback", path: "../HLSPlayback"),
        .package(name: "MediaPlayerCore", path: "../MediaPlayerCore"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
    ]

let rules: [Target] = [
        .target(name: "CallDeviceRouting"),
        .testTarget(name: "CallDeviceRoutingTests", dependencies: ["CallDeviceRouting"]),
        .target(
            name: "CallRules",
            dependencies: [.product(name: "ContentDigest", package: "BoundedInflate")] + engineModules,
            exclude: withoutEngine ? [
                "CallRemoval.swift", "CallSessionTerminationReason.swift", "CallTermination.swift", "ConferenceInvitationFailureBatch.swift",
                "GroupCallDredWeightsSettling.swift", "IncomingRinging.swift", "OpusDredWeightsLoader.swift",
            ] : []),
        .testTarget(
            name: "CallRulesTests",
            dependencies: ["CallRules"] + engineModules,
            exclude: withoutEngine ? [
                "CallRemovalTests.swift", "CallTerminationTests.swift", "ConferenceInvitationTests.swift", "DredTestDoubles.swift", "GroupCallDredSettingsTests.swift",
                "GroupCallDredWeightsSettlingTests.swift", "GroupCallEngineSelectionTests.swift", "IncomingRingingTests.swift", "OpusDredWeightsLoaderTests.swift",
            ] : []),
    ]

let mac: [Target] = portableOnly ? [] : [
        .target(name: "TelegramCallsCore",
            dependencies: [
                "CallDeviceRouting", "CallEngine", "CallRules", .product(name: "CallParts", package: "CallsMediaIsolation"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TgVoipWebrtc", package: "TgVoipWebrtc", condition: nil),
                .product(name: "BroadcastPlayback", package: "BroadcastPlayback"), .product(name: "HLSPlayback", package: "HLSPlayback"),
                .product(name: "MediaPlayerCore", package: "MediaPlayerCore"),
                .product(name: "TelegramMedia", package: "TelegramMedia"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/TelegramCallsCore",
            swiftSettings: [.unsafeFlags(["-Xcc", "-DWEBRTC_MAC=1"])]),
        .testTarget(name: "TelegramCallsCoreTests",
            dependencies: [
                "CallEngine", "TelegramCallsCore", .product(name: "BroadcastPlayback", package: "BroadcastPlayback"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "PlatformMac", package: "PlatformMac"),
            ],
            path: "Tests/TelegramCallsCoreTests",
            swiftSettings: [.unsafeFlags(["-Xcc", "-DWEBRTC_MAC=1"])],
            linkerSettings: engineLinks),
        .testTarget(name: "CCallEngineTests", dependencies: ["CCallEngine", .product(name: "CCallParts", package: "CallsMediaIsolation"), .product(name: "PartSamples", package: "CallsMediaIsolation")],
            cxxSettings: [.headerSearchPath("../../Sources/CCallEngine")] + engineSettings, linkerSettings: engineLinks),
    ]

let package = Package(
    name: "TelegramCallsCore",
    platforms: [.macOS(.v10_13)],
    products: products,
    dependencies: dependencies + others,
    targets: rules + engineTargets + mac,
    cxxLanguageStandard: .cxx20
)
