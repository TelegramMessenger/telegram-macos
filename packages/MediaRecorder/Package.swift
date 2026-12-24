// swift-tools-version:5.9

import Foundation
import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("PlatformMac", "../PlatformMac"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("PlatformServices", "../PlatformServices"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("InputDataUI", "../InputDataUI"),
    ("OpusBinding", "../../submodules/telegram-ios/submodules/OpusBinding"),
]

let package = Package(
    name: "MediaRecorder",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AppTooltips", targets: ["AppTooltips"]),
        .library(name: "MediaRecorder", targets: ["MediaRecorder"]),
    ],
    dependencies: deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(name: "AppTooltips", dependencies: [.product(name: "SharedCore", package: "SharedCore")]),
        .target(
            name: "MediaRecorder",
            dependencies: deps.map { .product(name: $0.0, package: $0.0, condition: nil) }),
        .testTarget(
            name: "MediaRecorderTests",
            dependencies: [
                "MediaRecorder",
                .product(name: "OnDeviceSpeech", package: "OnDeviceSpeech"),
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

if portableOnly {
package.products = []
package.dependencies = []
package.targets.removeAll { $0.name == "AppTooltips" }
let recorder = package.targets.first { $0.name == "MediaRecorder" }
recorder?.path = "Sources/MediaRecorder/PCM"
recorder?.dependencies = []
let tests = package.targets.first { $0.name == "MediaRecorderTests" }
tests?.path = "Tests/MediaRecorderTests/PCM"
tests?.dependencies = ["MediaRecorder"]
}
