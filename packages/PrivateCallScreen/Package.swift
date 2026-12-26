// swift-tools-version:5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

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
    ("tde2e/build/tde2e/lib", "tde2e"),
    ("tde2e/build/tde2e/lib", "tdutils"),
    ("libopus/build/libopus/lib", "opus"),
    ("Mozjpeg/build", "jpeg"),
]
let coreXprojects = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../core-xprojects").standardized
let coreLinkerFlags: [String] = coreLibraries.flatMap { ["-L", coreXprojects.appendingPathComponent($0.path).path, "-l\($0.name)"] }

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let macTests = ["CallVideoSourceDemandTests.swift", "CallWindowSourceTests.swift", "MetalCallVideoTests.swift", "PeerCallChromeLazyMacTests.swift",
                "PeerCallFrameMacTests.swift", "PeerCallLoomAvatarMacTests.swift", "PeerCallScreenAccessibilityTests.swift"]
let macPackages: [Package.Dependency] = portableOnly ? [] : [.package(name: "TelegramCallsCore", path: "../TelegramCallsCore"), .package(name: "LoomAppKit", path: "../LoomAppKit")]
let macModules: [Target.Dependency] = portableOnly ? [] : [.product(name: "CallEngine", package: "TelegramCallsCore"), .product(name: "LoomAppKit", package: "LoomAppKit")]

let package = Package(
    name: "PrivateCallScreen",
    platforms: [.macOS(.v10_13)],
    products: [
        // Products define the executables and libraries a package produces, and make them visible to other packages.
        .library(
            name: "PrivateCallScreen",
            targets: ["PrivateCallScreen"]),
    ],
    dependencies: [
        // Dependencies declare other packages that this package depends on.
        // .package(url: /* package url */, from: "1.0.0"),
        .package(name: "FeatureNavigation", path: "../FeatureNavigation"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "CallVideoLayer", path: "../CallVideoLayer"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"), .package(name: "TelegramTheme", path: "../TelegramTheme"), .package(name: "TelegramUtils", path: "../TelegramUtils"),
    ] + macPackages,
    targets: [
        // Targets are the basic building blocks of a package. A target can define a module or a test suite.
        // Targets can depend on other targets in this package, and on products in packages this package depends on.
        .target(
            name: "PrivateCallScreen",
            dependencies: [.product(name: "FeatureNavigation", package: "FeatureNavigation"), .product(name: "SharedCore", package: "SharedCore"),
                           .product(name: "LoomCore", package: "Loom"),
                           .product(name: "LoomUI", package: "Loom"),
                           .product(name: "InputDataUI", package: "InputDataUI"),
                           .product(name: "LoomTelegram", package: "LoomTelegram"),
                           .product(name: "CallVideoLayer", package: "CallVideoLayer", condition: nil),
                           .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil)],
            path: "Sources/",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "PrivateCallScreenTests",
            dependencies: [
                "PrivateCallScreen",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "ThemeTestSupport", package: "TelegramTheme"), .product(name: "UITestSupport", package: "TelegramUtils"),
                .product(name: "CallVideoLayer", package: "CallVideoLayer", condition: nil),
            ] + macModules,
            path: "Tests/PrivateCallScreenTests",
            exclude: portableOnly ? macTests : [],
            linkerSettings: portableOnly ? [] : [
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
