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

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let engine = ProcessInfo.processInfo.environment["TELEGRAM_ENGINE"] ?? ""
let withoutEngine = portableOnly && engine.isEmpty
let engineModules: [Target.Dependency] = withoutEngine ? [] : portableOnly
    ? ["Postbox", "SwiftSignalKit", "TelegramCore"].map { .product(name: $0, package: "TelegramEngine") }
    : [.product(name: "SharedCore", package: "SharedCore")]

let package = Package(
    name: "TelegramCallsCore",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "CallDeviceRouting", targets: ["CallDeviceRouting"]),
    ] + (portableOnly ? [] : [
        .library(name: "TelegramCallsCore", targets: ["TelegramCallsCore"]),
    ]),
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
    ] + (portableOnly ? (withoutEngine ? [] : [.package(name: "TelegramEngine", path: engine)]) : [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramVoip", path: "../../submodules/telegram-ios/submodules/TelegramVoip"),
        .package(name: "TgVoipWebrtc", path: "../../submodules/tgcalls"),
        .package(name: "TdBinding", path: "../../submodules/telegram-ios/third-party/td/TdBinding"),
        .package(name: "BroadcastPlayback", path: "../BroadcastPlayback"),
        .package(name: "MediaPlayerCore", path: "../MediaPlayerCore"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ]),
    targets: [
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
    ] + (portableOnly ? [] : [
        .target(name: "TelegramCallsCore",
            dependencies: [
                "CallDeviceRouting", "CallRules",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramVoip", package: "TelegramVoip", condition: nil),
                .product(name: "TgVoipWebrtc", package: "TgVoipWebrtc", condition: nil),
                .product(name: "TdBinding", package: "TdBinding", condition: nil),
                .product(name: "BroadcastPlayback", package: "BroadcastPlayback"),
                .product(name: "MediaPlayerCore", package: "MediaPlayerCore"),
                .product(name: "TelegramMedia", package: "TelegramMedia"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ],
            path: "Sources/TelegramCallsCore",
            swiftSettings: [.unsafeFlags(["-Xcc", "-DWEBRTC_MAC=1"])]),
        .testTarget(name: "TelegramCallsCoreTests",
            dependencies: [
                "TelegramCallsCore",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TgVoipWebrtc", package: "TgVoipWebrtc"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ],
            path: "Tests/TelegramCallsCoreTests",
            swiftSettings: [.unsafeFlags(["-Xcc", "-DWEBRTC_MAC=1"])],
            linkerSettings: [
                .unsafeFlags(coreLinkerFlags),
                .linkedFramework("VideoToolbox"), .linkedFramework("CoreMedia"),
                .linkedFramework("AudioToolbox"), .linkedFramework("CoreAudio"),
                .linkedFramework("AVFoundation"), .linkedFramework("ScreenCaptureKit"),
                .linkedLibrary("z"), .linkedLibrary("bz2"), .linkedLibrary("iconv"), .linkedLibrary("c++"),
            ]),
    ])
)
