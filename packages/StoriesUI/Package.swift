// swift-tools-version:5.9

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let creationPackages = ["InputView", "SharedCore", "TelegramRust", "TelegramTheme", "TelegramUtils"]
let rules: [Target] = [
    .target(name: "StoryViewerPolicy"),
    .testTarget(name: "StoryViewerPolicyTests", dependencies: ["StoryViewerPolicy"]),
    .target(name: "StoryRules", dependencies: [.product(name: "LoomApp", package: "Loom"), "PlatformServices", .product(name: "TelegramRust", package: "TelegramRust")]),
    .testTarget(name: "StoryRulesTests", dependencies: ["StoryRules", .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomCore", package: "Loom")],
                linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]),
]
let macOnlyTests = ["StoryExportDrawingTests.swift", "StoryStillVideoMacTests.swift"]
let creation: [Target] = [
    .target(name: "StoryCreation", dependencies: [
        "StoryRules", .product(name: "LoomApp", package: "Loom"), .product(name: "LoomGeometry", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
    ] + creationPackages.map { .product(name: $0, package: $0) }),
    .testTarget(name: "StoryCreationTests", dependencies: [
        "StoryCreation", .product(name: "LoomApp", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
    ] + (["InputView", "SharedCore", "TelegramUtils"] + (portableOnly ? [] : ["LoomAppKit"])).map { .product(name: $0, package: $0) }, exclude: portableOnly ? macOnlyTests : []),
]
let shared: [Package.Dependency] = [.package(name: "Loom", path: "../Loom"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramRust", path: "../TelegramRust")]

let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let whole = !portableOnly || !engine.isEmpty
let engineModules: [Target.Dependency] = ["RangeSet", "SwiftSignalKit", "TelegramCore"].map { .product(name: $0, package: "TelegramEngine") }
let engineTests: [Target.Dependency] = [.product(name: "NetworkPrimitives", package: "TelegramEngine")]
let content: [Target.Dependency] = portableOnly ? [.product(name: "Strings", package: "Strings"), .product(name: "FoundationUtils", package: "FoundationUtils")] + engineModules : [.product(name: "SharedCore", package: "SharedCore")]
let screenPackages = [
    "SharedCore", "InlineStickerLayer", "TelegramTheme", "TelegramContext", "TelegramUtils", "InputDataUI", "LoomTelegramAPI", "FeatureNavigation", "HiddenChats", "AppAnalytics", "InputTextView", "MediaPlayerCore",
    "LottiePlayer", "TelegramMediaImages", "TelegramMedia", "ChatCore", "ChatModeTypes", "ChatHistoryModel", "TelegramCallsCore",
    "ChatInputPanel", "ChatMessageContent", "MediaRecorder", "TelegramHelpers",
]
let macOnlyScreenTests = [
    "StoriesMacTestSupport.swift", "StoryCaptionAccessibilityTests.swift", "StoryMorphTests.swift", "StorySharingTests.swift", "StoryViewerLoomMenusTests.swift",
    "StoryViewerScrollTests.swift", "StoryViewerWiringTests.swift", "StoryVolumeLoomMenuTests.swift",
]
let systemPackages: [Package.Dependency] = portableOnly
    ? [.package(name: "TelegramEngine", path: engine), .package(name: "Strings", path: "../Strings"), .package(name: "FoundationUtils", path: "../FoundationUtils")]
    : [.package(name: "LoomAppKit", path: "../LoomAppKit")]
let nativeFolders = ["webrtc/build/webrtc", "openssl/build/openssl/lib", "ffmpeg/build/ffmpeg/lib", "OpenH264/build/output/lib", "libvpx/build/libvpx/lib", "dav1d/build/dav1d/lib",
                     "libopus/build/libopus/lib", "Mozjpeg/build", "tde2e/build/tde2e/lib"]
let nativeLibraries = ["mac_framework_objc_static", "ssl", "crypto", "avformat", "avcodec", "swresample", "avutil", "openh264", "vpx", "dav1d", "opus", "jpeg", "tde2e", "tdutils"]
let callLinks: [LinkerSetting] = [.unsafeFlags(nativeFolders.map { "-L\(Context.packageDirectory)/../../core-xprojects/\($0)" } + nativeLibraries.map { "-l" + $0 })]
    + ["VideoToolbox", "CoreMedia", "AudioToolbox", "CoreAudio", "AVFoundation", "ScreenCaptureKit"].map { .linkedFramework($0) }
    + ["z", "bz2", "iconv", "c++"].map { .linkedLibrary($0) }
let screens: [Target] = [
    .target(name: "StoryContent", dependencies: [.product(name: "ChatPermissions", package: "ChatModeTypes"), .product(name: "LoomApp", package: "Loom")] + content),
    .testTarget(name: "StoryContentTests", dependencies: [
        "StoryContent", .product(name: "AccountTestSupport", package: "TelegramContext"), .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCompiler", package: "Loom"),
    ] + content + (portableOnly ? engineTests : [])),
    .target(
        name: "StoriesUI",
        dependencies: [
            .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"), .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
            "StoryContent", "StoryCreation", "StoryRules", "StoryViewerPolicy", .product(name: "ChatPermissions", package: "ChatModeTypes"),
            .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"), .product(name: "InputView", package: "InputView"), .product(name: "PlatformServices", package: "PlatformServices"),
        ] + screenPackages.map { .product(name: $0, package: $0) },
        path: "Sources/StoriesUI",
        exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    .testTarget(
        name: "StoriesUITests",
        dependencies: [
            "StoriesUI", "StoryContent", .product(name: "AccountTestSupport", package: "TelegramContext"), .product(name: "UITestSupport", package: "TelegramUtils"), .product(name: "InputView", package: "InputView"), .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "LoomTelegram", package: "LoomTelegram"), .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
        ] + (["LoomTelegramAPI", "FeatureNavigation", "ChatCore", "SharedCore", "TelegramContext", "ChatModeTypes", "InputDataUI", "TelegramTheme", "InputTextView", "InstantPageRendering", "MediaRecorder"] + (portableOnly ? [] : ["LoomAppKit"]))
            .map { .product(name: $0, package: $0) },
        path: "Tests/StoriesUITests",
        exclude: portableOnly ? macOnlyScreenTests : [],
        linkerSettings: portableOnly ? [] : callLinks),
]

let package = Package(
    name: "StoriesUI",
    platforms: portableOnly ? nil : [.macOS(.v10_13)],
    products: whole ? [.library(name: "StoriesUI", targets: ["StoriesUI"])] : [],
    dependencies: shared + (whole ? systemPackages + (["LoomTelegram", "InputView", "InstantPageRendering", "TelegramCoreBackend"] + screenPackages).map { .package(name: $0, path: "../" + $0) } : []),
    targets: rules + (whole ? creation + screens : [])
)
