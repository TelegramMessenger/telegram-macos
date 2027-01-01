// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let onMac = TargetDependencyCondition.when(platforms: [.macOS])
let macPackages: [Package.Dependency] = portableOnly ? [] : [.package(name: "LoomAppKit", path: "../LoomAppKit")]
let windowProducts: [Target.Dependency] = [portableOnly ? .product(name: "LoomSignalBridge", package: "SharedCore") : .product(name: "LoomAppKit", package: "LoomAppKit", condition: onMac)]
let linksCalls = !portableOnly || Context.environment["CLIENT_CALLS_LIBRARY"]?.isEmpty == false

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramUtils", "../TelegramUtils"),
    ("MediaPlayerCore", "../MediaPlayerCore"),
    ("LottiePlayer", "../LottiePlayer"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("TelegramCallsCore", "../TelegramCallsCore"),
    ("PrivateCallScreen", "../PrivateCallScreen"),
    ("CallVideoLayer", "../CallVideoLayer"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("InputDataUI", "../InputDataUI"),
]

let packages: [Package.Dependency] = [
    .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
    .package(name: "Loom", path: "../Loom"),
    .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
]
let products: [Target.Dependency] = [
    .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"), .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
    .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
    .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
]
let screens: Target = .target(
    name: "CallsUI",
    dependencies: products + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
    path: "Sources/CallsUI",
    exclude: ["Loom"],
    swiftSettings: portableOnly ? [] : [.unsafeFlags(["-Xcc", "-DWEBRTC_MAC=1"])], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")])
let testProducts: [Target.Dependency] = [
    "CallsUI",
    .product(name: "InputDataUI", package: "InputDataUI"),
    .product(name: "LoomApp", package: "Loom"),
    .product(name: "LoomTelegram", package: "LoomTelegram"),
    .product(name: "LoomUI", package: "Loom"),
    .product(name: "SharedCore", package: "SharedCore"),
    .product(name: "TelegramCallsCore", package: "TelegramCallsCore"), .product(name: "TelegramContext", package: "TelegramContext"),
    .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "PlatformServices", package: "PlatformServices"),
]
let nativeFolders = ["webrtc/build/webrtc", "openssl/build/openssl/lib", "ffmpeg/build/ffmpeg/lib", "OpenH264/build/output/lib", "libvpx/build/libvpx/lib", "dav1d/build/dav1d/lib",
                     "libopus/build/libopus/lib", "Mozjpeg/build", "tde2e/build/tde2e/lib"]
let nativeLibraries = ["mac_framework_objc_static", "ssl", "crypto", "avformat", "avcodec", "swresample", "avutil", "openh264", "vpx", "dav1d", "opus", "jpeg", "tde2e", "tdutils"]
let callLinks: [LinkerSetting] = [.unsafeFlags(nativeFolders.map { "-L\(Context.packageDirectory)/../../core-xprojects/\($0)" } + nativeLibraries.map { "-l" + $0 })]
    + ["VideoToolbox", "CoreMedia", "AudioToolbox", "CoreAudio", "AVFoundation", "ScreenCaptureKit"].map { .linkedFramework($0) }
    + ["z", "bz2", "iconv", "c++"].map { .linkedLibrary($0) }
let tests: Target = .testTarget(name: "CallsUITests", dependencies: testProducts + windowProducts, linkerSettings: portableOnly ? [] : callLinks)

let package = Package(
    name: "CallsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "CallsUI", targets: ["CallsUI"]),
    ],
    dependencies: packages + macPackages + deps.map { .package(name: $0.0, path: $0.1) },
    targets: linksCalls ? [screens, tests] : [screens]
)
