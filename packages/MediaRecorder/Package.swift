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
let hasOpus = !portableOnly || !folder.isEmpty
let nativeOpus = !portableOnly || (hasEngine && !folder.isEmpty)
let opus: [Target.Dependency] = nativeOpus ? ["OpusPackets"] : []
let testOpus: [Target.Dependency] = portableOnly ? opus : opus + [.product(name: "OpusBinding", package: "OpusBinding", condition: .when(platforms: [.macOS]))]
let opusPackages: [Package.Dependency] = portableOnly ? [] : [.package(name: "OpusBinding", path: "../../submodules/telegram-ios/submodules/OpusBinding")]
#if os(Windows)
let opusLibrary = "opus.lib"
#else
let opusLibrary = "libopus.a"
#endif
let macOpus = "\(Context.packageDirectory)/../../core-xprojects/libopus/build/libopus"
let opusHeaders = !folder.isEmpty ? "\(folder)/include/third_party/opus/src/include" : "\(macOpus)/include/opus"
let opusLinks: [LinkerSetting] = !folder.isEmpty ? [.unsafeFlags(["\(folder)/lib/\(opusLibrary)"]), .linkedLibrary("m", .when(platforms: [.linux]))] : [.unsafeFlags(["-L\(macOpus)/lib"]), .linkedLibrary("opus")]
let opusTargets: [Target] = hasOpus ? [
    .target(name: "COpusPackets", cSettings: [.unsafeFlags(["-I\(opusHeaders)"])], linkerSettings: opusLinks),
    .target(name: "OpusPackets", dependencies: ["COpusPackets", "VoiceRecording"]),
    .testTarget(name: "OpusPacketsTests", dependencies: ["OpusPackets", "VoiceRecording", .product(name: "PlatformServices", package: "PlatformServices")]),
] : []
let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("PlatformServices", "../PlatformServices"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("InputDataUI", "../InputDataUI"),
    ("LottiePlayer", "../LottiePlayer"),
]

let package = Package(
    name: "MediaRecorder",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MediaRecorder", targets: ["MediaRecorder"]),
    ] + (portableOnly && !folder.isEmpty ? [.library(name: "OpusPackets", targets: ["OpusPackets", "VoiceRecording"])] : []),
    dependencies: [.package(name: "Loom", path: "../Loom"), .package(name: "TelegramRust", path: "../TelegramRust")] + opusPackages + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "MediaRecorder",
            dependencies: ["VoiceRecording", .product(name: "LoomApp", package: "Loom"), .product(name: "TelegramRust", package: "TelegramRust")] + opus + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            swiftSettings: nativeOpus ? [.define("MEDIA_RECORDER_OPUS_PACKETS")] : nil),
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
                .product(name: "TelegramRust", package: "TelegramRust"),
            ] + testOpus,
            exclude: portableOnly ? ["RecorderTrimAndDataItemTests.swift"] : [],
            swiftSettings: nativeOpus ? [.define("MEDIA_RECORDER_OPUS_PACKETS")] : nil),
    ] + opusTargets
)

if portableOnly && !hasEngine {
package.products = !folder.isEmpty ? [.library(name: "OpusPackets", targets: ["OpusPackets", "VoiceRecording"])] : []
package.dependencies = [.package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramRust", path: "../TelegramRust")]
package.targets.removeAll { !["VoiceFixtures", "VoiceRecording", "VoiceRecordingTests", "COpusPackets", "OpusPackets", "OpusPacketsTests"].contains($0.name) }
}
