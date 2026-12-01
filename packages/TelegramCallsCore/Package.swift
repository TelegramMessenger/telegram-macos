// swift-tools-version:5.5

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

let package = Package(
    name: "TelegramCallsCore",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramCallsCore", targets: ["TelegramCallsCore"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "OnDeviceSpeech", path: "../OnDeviceSpeech"),
        .package(name: "TelegramVoip", path: "../../submodules/telegram-ios/submodules/TelegramVoip"),
        .package(name: "TgVoipWebrtc", path: "../../submodules/tgcalls"),
        .package(name: "TdBinding", path: "../../submodules/telegram-ios/third-party/td/TdBinding"),
        .package(name: "CallVideoLayer", path: "../CallVideoLayer"),
        .package(name: "BroadcastPlayback", path: "../BroadcastPlayback"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "TelegramMediaUtils", path: "../TelegramMediaUtils"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "GeneralRows", path: "../GeneralRows"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "SystemPermissions", path: "../SystemPermissions"),
        .package(name: "ProxyUtils", path: "../ProxyUtils"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ],
    targets: [
        .target(
            name: "TelegramCallsCore",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "OnDeviceSpeech", package: "OnDeviceSpeech"),
                .product(name: "TelegramVoip", package: "TelegramVoip", condition: nil),
                .product(name: "TgVoipWebrtc", package: "TgVoipWebrtc", condition: nil),
                .product(name: "TdBinding", package: "TdBinding", condition: nil),
                .product(name: "CallVideoLayer", package: "CallVideoLayer", condition: nil),
                .product(name: "BroadcastPlayback", package: "BroadcastPlayback"),
                .product(name: "TelegramMedia", package: "TelegramMedia"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer"),
                .product(name: "TelegramMediaUtils", package: "TelegramMediaUtils", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "GeneralRows", package: "GeneralRows", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "SystemPermissions", package: "SystemPermissions", condition: nil),
                .product(name: "ProxyUtils", package: "ProxyUtils", condition: nil),
            ],
            path: "Sources/TelegramCallsCore",
            swiftSettings: [.unsafeFlags(["-Xcc", "-DWEBRTC_MAC=1"])]),
        .testTarget(
            name: "TelegramCallsCoreTests",
            dependencies: [
                "TelegramCallsCore",
                .product(name: "TelegramMediaUtils", package: "TelegramMediaUtils", condition: nil),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/TelegramCallsCoreTests",
            swiftSettings: [.unsafeFlags(["-Xcc", "-DWEBRTC_MAC=1"])],
            linkerSettings: [
                .unsafeFlags(coreLinkerFlags),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedLibrary("z"),
                .linkedLibrary("bz2"),
                .linkedLibrary("iconv"),
                .linkedLibrary("c++"),
            ]),
    ]
)
