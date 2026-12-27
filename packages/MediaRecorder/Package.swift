// swift-tools-version:5.9

import Foundation
import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false
let folder = Context.environment["VOICE_OPUS_LIBRARY"] ?? ""
let nativeOpus = portableOnly && hasEngine && !folder.isEmpty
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
    ("LottiePlayer", "../LottiePlayer"),
]

let package = Package(
    name: "MediaRecorder",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AppTooltips", targets: ["AppTooltips"]),
        .library(name: "MediaRecorder", targets: ["MediaRecorder"]),
    ],
    dependencies: [.package(name: "Loom", path: "../Loom"), .package(name: "TelegramRust", path: "../TelegramRust")] + opusPackages + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(name: "AppTooltips", dependencies: [.product(name: "SharedCore", package: "SharedCore")]),
        .target(
            name: "MediaRecorder",
            dependencies: ["VideoMessageRules", "VoiceRecording", .product(name: "LoomCore", package: "Loom")] + opus + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            swiftSettings: nativeOpus ? [.define("MEDIA_RECORDER_OPUS_PACKETS")] : nil),
        .target(name: "VideoMessageRules"),
        .testTarget(name: "VideoMessageRulesTests", dependencies: ["VideoMessageRules"]),
        .target(name: "VoiceRecording", dependencies: [.product(name: "PlatformServices", package: "PlatformServices"), .product(name: "TelegramRust", package: "TelegramRust")]),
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
package.dependencies = [.package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramRust", path: "../TelegramRust")]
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
        linkerSettings: [.unsafeFlags(["\(folder)/lib/\(opusLibrary)"]), .linkedLibrary("m", .when(platforms: [.linux, .android]))]),
    .target(name: "OpusPackets", dependencies: ["COpusPackets", "VoiceRecording"]),
    .testTarget(name: "OpusPacketsTests", dependencies: ["OpusPackets", "VoiceRecording", .product(name: "PlatformServices", package: "PlatformServices")]),
]
}
