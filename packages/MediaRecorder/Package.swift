// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("AudioRecording", "../AudioRecording"),
    ("MediaSenderTypes", "../MediaSenderTypes"),
    ("LottieRenderHooks", "../LottieRenderHooks"),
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
                .product(name: "AudioRecording", package: "AudioRecording"),
                .product(name: "SharedCore", package: "SharedCore"),
            ]),
    ]
)
