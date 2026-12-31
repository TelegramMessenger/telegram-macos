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

let deps: [(String, String)] = [
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("SharedCore", "../SharedCore"),
    ("HiddenChats", "../HiddenChats"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("LocalAnimations", "../LocalAnimations"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("ChatCore", "../ChatCore"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("ChatMessageContent", "../ChatMessageContent"),
    ("SceneEffects", "../SceneEffects"),
    ("TelegramMedia", "../TelegramMedia"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("LoomTelegramAPI", "../LoomTelegramAPI"),
]

let rules: [Target] = [
    .target(name: "NewsRules", dependencies: [
        .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "TelegramRust", package: "TelegramRust"),
    ]),
    .testTarget(name: "NewsRulesTests", dependencies: ["NewsRules"]),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false

let package = portableOnly && !hasEngine ? Package(name: "NewsUI", platforms: [.macOS(.v10_13)], dependencies: [.package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramRust", path: "../TelegramRust")], targets: rules) : Package(
    name: "NewsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "NewsUI", targets: ["NewsUI"]),
    ],
    dependencies: [
        .package(name: "LockdownMode", path: "../LockdownMode"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: rules + [
        .target(
            name: "NewsUI",
            dependencies: ["NewsRules", .product(name: "TelegramRust", package: "TelegramRust"), .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "LockdownDialogs", package: "LockdownMode"),
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/NewsUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "NewsUITests",
            dependencies: [
                "NewsUI",
                "NewsRules",
                .product(name: "AccountTestSupport", package: "TelegramContext"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "UITestSupport", package: "TelegramUtils"),
            ],
            exclude: [portableOnly ? "Mac" : "Portable"],
            linkerSettings: [
                .unsafeFlags(coreLinkerFlags),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AVFoundation"),
                .linkedLibrary("z"),
                .linkedLibrary("bz2"),
                .linkedLibrary("iconv"),
                .linkedLibrary("c++"),
            ]),
    ]
)

if portableOnly && hasEngine {
    package.targets.filter { $0.name.hasPrefix("NewsUI") }.forEach { target in
        target.dependencies.append(.product(name: "LoomSignalBridge", package: "SharedCore"))
        target.linkerSettings = nil
    }
    package.targets.first { $0.name == "NewsUITests" }?.linkerSettings = [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]
}
