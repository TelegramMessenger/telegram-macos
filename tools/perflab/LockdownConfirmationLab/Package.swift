// swift-tools-version:5.9
import PackageDescription

let nativeLibraries = Context.packageDirectory + "/../../../core-xprojects"
let nativeLibraryDirectories = [
    "/webrtc/build/webrtc",
    "/ffmpeg/build/ffmpeg/lib",
    "/libopus/build/libopus/lib",
    "/libvpx/build/libvpx/lib",
    "/OpenH264/build/output/lib",
    "/dav1d/build/dav1d/lib",
]

let package = Package(
    name: "LockdownConfirmationLab",
    platforms: [.macOS(.v12)],
    products: [
        .executable(name: "LockdownConfirmationLab", targets: ["LockdownConfirmationLab"]),
    ],
    dependencies: [
        .package(name: "AlertsUI", path: "../../../packages/AlertsUI"),
        .package(name: "TGUIKit", path: "../../../packages/TGUIKit"),
        .package(name: "TelegramTheme", path: "../../../packages/TelegramTheme"),
        .package(name: "TelegramMedia", path: "../../../packages/TelegramMedia"),
        .package(name: "TLottie", path: "../../../packages/TLottie"),
        .package(name: "Localization", path: "../../../packages/Localization"),
        .package(name: "ColorPalette", path: "../../../packages/ColorPalette"),
        .package(name: "InAppSettings", path: "../../../packages/InAppSettings"),
        .package(name: "RingBuffer", path: "Compatibility/RingBuffer"),
        .package(name: "EmojiData", path: "Compatibility/EmojiData"),
        .package(name: "SSignalKit", path: "../../../submodules/telegram-ios/submodules/SSignalKit"),
        .package(name: "rnoise", path: "../../../submodules/telegram-ios/third-party/rnnoise"),
    ],
    targets: [
        .executableTarget(
            name: "LockdownConfirmationLab",
            dependencies: [
                .product(name: "AlertsUI", package: "AlertsUI"),
                .product(name: "TGUIKit", package: "TGUIKit"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramMedia", package: "TelegramMedia"),
                .product(name: "TLottie", package: "TLottie"),
                .product(name: "Localization", package: "Localization"),
                .product(name: "ColorPalette", package: "ColorPalette"),
                .product(name: "InAppSettings", package: "InAppSettings"),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Sources",
            resources: [.copy("Resources/en-catalog.lproj")],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-dead_strip"] + nativeLibraryDirectories.map { "-L" + nativeLibraries + $0 }),
                .linkedLibrary("mac_framework_objc_static"),
                .linkedLibrary("avformat"),
                .linkedLibrary("avcodec"),
                .linkedLibrary("avutil"),
                .linkedLibrary("swresample"),
                .linkedLibrary("opus"),
                .linkedLibrary("vpx"),
                .linkedLibrary("openh264"),
                .linkedLibrary("dav1d"),
                .linkedLibrary("bz2"),
                .linkedLibrary("iconv"),
            ]),
    ]
)
