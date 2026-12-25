// swift-tools-version:5.9

import Foundation
import PackageDescription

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
    dependencies: [.package(name: "Loom", path: "../Loom"), .package(name: "OpusBinding", path: "../../submodules/telegram-ios/submodules/OpusBinding")] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(name: "AppTooltips", dependencies: [.product(name: "SharedCore", package: "SharedCore")]),
        .target(
            name: "MediaRecorder",
            dependencies: ["VideoMessageRules", "VoiceRecording", .product(name: "LoomCore", package: "Loom"), .product(name: "OpusBinding", package: "OpusBinding", condition: .when(platforms: [.macOS]))] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) }),
        .target(name: "VideoMessageRules"),
        .testTarget(name: "VideoMessageRulesTests", dependencies: ["VideoMessageRules"]),
        .target(name: "VoiceRecording", dependencies: [.product(name: "PlatformServices", package: "PlatformServices")]),
        .testTarget(name: "VoiceRecordingTests", dependencies: ["VoiceRecording", .product(name: "PlatformServices", package: "PlatformServices")]),
        .testTarget(
            name: "MediaRecorderTests",
            dependencies: [
                "MediaRecorder", "VoiceRecording",
                .product(name: "OpusBinding", package: "OpusBinding"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
            ]),
    ]
)

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false

if portableOnly && !hasEngine {
package.products = []
package.dependencies = [.package(name: "PlatformServices", path: "../PlatformServices")]
package.targets.removeAll { !["VideoMessageRules", "VideoMessageRulesTests", "VoiceRecording", "VoiceRecordingTests"].contains($0.name) }
} else if portableOnly {
package.dependencies.removeAll { if case let .fileSystem(name, _) = $0.kind { return name == "OpusBinding" } else { return false } }
for target in package.targets {
    target.dependencies.removeAll { if case let .productItem(name, _, _, _) = $0 { return name == "OpusBinding" } else { return false } }
    if target.name == "MediaRecorderTests" { target.exclude = ["RecorderTrimAndDataItemTests.swift"] }
}
}

#if os(Windows)
let opusLibrary = "opus.lib"
#else
let opusLibrary = "libopus.a"
#endif

let folder = Context.environment["VOICE_OPUS_LIBRARY"] ?? ""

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
