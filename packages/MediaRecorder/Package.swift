// swift-tools-version:5.9

import Foundation
import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false
var folder = Context.environment["VOICE_OPUS_LIBRARY"] ?? ""
#if os(Linux)
if hasEngine, folder.isEmpty, let calls = Context.environment["CLIENT_CALLS_LIBRARY"], !calls.isEmpty {
    let root = URL(fileURLWithPath: calls).deletingLastPathComponent().path
    if FileManager.default.fileExists(atPath: root + "/lib/libopus.a"),
       FileManager.default.fileExists(atPath: root + "/include/third_party/opus/src/include/opus.h") {
        folder = root
    }
}
#endif
#if os(Windows) || os(Linux)
let nativeOpus = hasEngine && !folder.isEmpty
#else
let nativeOpus = false
#endif
let opus: [Target.Dependency] = nativeOpus ? ["OpusPackets"] : portableOnly ? [] : [.product(name: "OpusBinding", package: "OpusBinding", condition: .when(platforms: [.macOS]))]
let opusPackages: [Package.Dependency] = portableOnly ? [] : [.package(name: "OpusBinding", path: "../../submodules/telegram-ios/submodules/OpusBinding")]
let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("PlatformServices", "../PlatformServices"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("InputDataUI", "../InputDataUI"),
]

let package = Package(
    name: "MediaRecorder",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AppTooltips", targets: ["AppTooltips"]),
        .library(name: "MediaRecorder", targets: ["MediaRecorder"]),
    ],
    dependencies: [.package(name: "Loom", path: "../Loom")] + opusPackages + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(name: "AppTooltips", dependencies: [.product(name: "SharedCore", package: "SharedCore")]),
        .target(
            name: "MediaRecorder",
            dependencies: ["VideoMessageRules", "VoiceRecording", .product(name: "LoomCore", package: "Loom")] + opus + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            swiftSettings: nativeOpus ? [.define("MEDIA_RECORDER_OPUS_PACKETS")] : nil),
        .target(name: "VideoMessageRules"),
        .testTarget(name: "VideoMessageRulesTests", dependencies: ["VideoMessageRules"]),
        .target(name: "VoiceRecording", dependencies: [.product(name: "PlatformServices", package: "PlatformServices")]),
        .target(name: "VoiceFixtures", dependencies: ["VoiceRecording"], path: "Tests/VoiceFixtures"),
        .testTarget(name: "VoiceRecordingTests", dependencies: ["VoiceFixtures", "VoiceRecording", .product(name: "PlatformServices", package: "PlatformServices")]),
        .testTarget(
            name: "MediaRecorderTests",
            dependencies: [
                "MediaRecorder", "VoiceFixtures", "VoiceRecording",
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
            ] + opus,
            exclude: portableOnly ? ["RecorderTrimAndDataItemTests.swift"] : [],
            swiftSettings: nativeOpus ? [.define("MEDIA_RECORDER_OPUS_PACKETS")] : nil),
    ]
)

if portableOnly && !hasEngine {
package.products = []
package.dependencies = [.package(name: "PlatformServices", path: "../PlatformServices")]
package.targets.removeAll { !["VideoMessageRules", "VideoMessageRulesTests", "VoiceFixtures", "VoiceRecording", "VoiceRecordingTests"].contains($0.name) }
}

#if os(Windows)
let opusLibrary = "opus.lib"
#else
let opusLibrary = "libopus.a"
#endif

if portableOnly && !folder.isEmpty {
package.products.append(.library(name: "OpusPackets", targets: ["OpusPackets", "VoiceRecording"]))
package.targets += [
    .target(
        name: "COpusPackets",
        cSettings: [.unsafeFlags(["-I\(folder)/include/third_party/opus/src/include"])],
        linkerSettings: [.unsafeFlags(["\(folder)/lib/\(opusLibrary)"]), .linkedLibrary("m", .when(platforms: [.linux]))]),
    .target(name: "OpusPackets", dependencies: ["COpusPackets", "VoiceRecording"]),
    .testTarget(name: "OpusPacketsTests", dependencies: ["OpusPackets", "VoiceRecording", .product(name: "PlatformServices", package: "PlatformServices")]),
]
}
