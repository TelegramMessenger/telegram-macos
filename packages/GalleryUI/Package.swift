// swift-tools-version:5.9

import PackageDescription

let recognition: [Target] = [
    .target(name: "GalleryRecognitionModel"),
    .testTarget(name: "GalleryRecognitionModelTests", dependencies: ["GalleryRecognitionModel"]),
]
let recognitionLibraries = ["InputDataUI", "OnDeviceSpeech", "PlatformServices", "SharedCore", "TelegramTheme"].map { Target.Dependency.product(name: $0, package: $0) }
    + ["LoomApp", "LoomUI"].map { .product(name: $0, package: "Loom") }
#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""

let recognitionScreen: [Target] = [
    .target(name: "GalleryRecognition", dependencies: ["GalleryRecognitionModel"] + recognitionLibraries,
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    .testTarget(name: "GalleryRecognitionTests", dependencies: ["GalleryRecognition", .product(name: "AccountTestSupport", package: "TelegramContext"), .product(name: "DocumentXPC", package: "DocumentXPC"), .product(name: "LoomTelegram", package: "LoomTelegram"), .product(name: "UITestSupport", package: "TelegramUtils")] + recognitionLibraries
        + (portableOnly ? [] : [.product(name: "MacPixels", package: "PlatformMac")])),
]

let modelLibraries: [Target.Dependency] = ["Loom3D", "LoomApp", "LoomCore", "LoomUI"].map { .product(name: $0, package: "Loom") }
    + ["InputDataUI", "LoomTelegramAPI", "PlatformServices", "TelegramRust", "TelegramTheme"].map { .product(name: $0, package: $0) }
    + [.product(name: "ModelPreviewCore", package: "TelegramXPC")] + (portableOnly ? [.product(name: "LoomSignalBridge", package: "SharedCore")] : [])
let models: [Target] = [
    .target(name: "GalleryModels", dependencies: modelLibraries, exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    .testTarget(name: "GalleryModelsTests", dependencies: [
        "GalleryModels", .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "ModelPreviewCore", package: "TelegramXPC"), .product(name: "ModelPreviewServer", package: "TelegramXPC"),
        .product(name: "PlatformServices", package: "PlatformServices"),
    ] + ["Loom3D", "LoomApp", "LoomCore", "LoomGLTF", "LoomUI"].map { .product(name: $0, package: "Loom") }
        + (portableOnly ? [.product(name: "LoomSignalBridge", package: "SharedCore"), .product(name: "SharedCore", package: "SharedCore"), .product(name: "TelegramTheme", package: "TelegramTheme")] : []),
        exclude: portableOnly ? [] : ["ModelPreviewSharedViewTests.swift"]),
]

let galleryRules: Target = .target(
    name: "GalleryRules",
    dependencies: [
        .product(name: "HLSPlayback", package: "HLSPlayback"),
        .product(name: "LoomGeometry", package: "Loom"),
        .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "SharedCore", package: "SharedCore"),
        .product(name: "TelegramRust", package: "TelegramRust"),
    ])
let galleryRulesTests: Target = .testTarget(
    name: "GalleryRulesTests",
    dependencies: ["GalleryRules", .product(name: "HLSPlayback", package: "HLSPlayback"), .product(name: "SharedCore", package: "SharedCore")])

let playerLibraries = ["HLSPlayback", "LottiePlayer", "MediaPlayerCore", "SharedCore", "TelegramMedia"]
let galleryPlayer: Target = .target(
    name: "GalleryPlayer",
    dependencies: playerLibraries.map { .product(name: $0, package: $0) })
let galleryPlayerTests: Target = .testTarget(
    name: "GalleryPlayerTests",
    dependencies: ["GalleryPlayer", .product(name: "AccountTestSupport", package: "TelegramContext")] + ["HLSPlayback", "LottiePlayer", "MediaPlayerCore", "SharedCore", "TelegramMedia"].map { .product(name: $0, package: $0) }
        + (portableOnly ? [] : [.product(name: "PlatformMac", package: "PlatformMac", condition: .when(platforms: [.macOS]))]))

let package: Package
if !portableOnly || !engine.isEmpty {
let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramMedia", "../TelegramMedia"),
    ("MediaPlayerCore", "../MediaPlayerCore"),
    ("LottiePlayer", "../LottiePlayer"),
    ("HLSPlayback", "../HLSPlayback"),
    ("MediaDecodeXPC", "../MediaDecodeXPC"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("InputTextView", "../InputTextView"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("HiddenChats", "../HiddenChats"),
    ("AppAnalytics", "../AppAnalytics"),
    ("DocumentXPC", "../DocumentXPC"),
    ("InstantPageRendering", "../InstantPageRendering"),
]

let macPackages: [Package.Dependency] = portableOnly ? [] : ["ImageDecodeXPC", "LoomAppKit", "PlatformMac"].map { .package(name: $0, path: "../" + $0) }
let named: [Package.Dependency] = deps.map { .package(name: $0.0, path: $0.1) } + [.package(name: "InlineStickerLayer", path: "../InlineStickerLayer")]
let shared: [Target.Dependency] = deps.map { .product(name: $0.0, package: $0.0) }
let macTests: [Target.Dependency] = portableOnly ? [] : [.product(name: "ImageDecodeServer", package: "ImageDecodeXPC"), .product(name: "LoomAppKit", package: "LoomAppKit")]
let screens: [Target] = [
    galleryRules,
    galleryRulesTests,
    galleryPlayer,
    galleryPlayerTests,
    .target(
        name: "GalleryUI",
        dependencies: [
            "GalleryPlayer",
            "GalleryRules",
            "GalleryRecognition",
            .product(name: "CaptureExclusion", package: "ChatHeaderPanels"), .product(name: "ChatPermissions", package: "ChatModeTypes"),
            .product(name: "InlineText", package: "InlineStickerLayer"),
            .product(name: "LockdownDialogs", package: "LockdownMode"),
            .product(name: "LockdownMode", package: "LockdownMode"),
            .product(name: "LoomApp", package: "Loom"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomGeometry", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "PlatformServices", package: "PlatformServices"),
            "FilePreviewRules",
        ] + shared,
        path: "Sources/GalleryUI",
        exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    .testTarget(
        name: "GalleryUITests",
        dependencies: [
            "GalleryPlayer",
            "GalleryUI", "GalleryRecognition", .product(name: "AccountTestSupport", package: "TelegramContext"), .product(name: "FeatureNavigation", package: "FeatureNavigation"), .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "SharedCore", package: "SharedCore"), .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "UITestSupport", package: "TelegramUtils"), .product(name: "TelegramMedia", package: "TelegramMedia"),
            .product(name: "AppAnalytics", package: "AppAnalytics"), .product(name: "LockdownMode", package: "LockdownMode"),
            .product(name: "ChatModeTypes", package: "ChatModeTypes"),
            .product(name: "MediaPlayerCore", package: "MediaPlayerCore"),
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "InputTextView", package: "InputTextView"), .product(name: "InputView", package: "InputView"),
            .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomGeometry", package: "Loom"),
        ] + macTests,
        path: "Tests/GalleryUITests"),
    .target(name: "FilePreviewRules", dependencies: [.product(name: "PlatformServices", package: "PlatformServices")]),
    .testTarget(name: "FilePreviewRulesTests", dependencies: ["FilePreviewRules", .product(name: "NamedPipeFixtures", package: "PlatformServices")]),
]

package = Package(
    name: "GalleryUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "GalleryUI", targets: ["GalleryUI"]),
        .library(name: "GalleryModels", targets: ["GalleryModels"]),
        .library(name: "GalleryPlayer", targets: ["GalleryPlayer"]),
        .library(name: "GalleryRules", targets: ["GalleryRules"]),
    ],
    dependencies: [
        .package(name: "ChatHeaderPanels", path: "../ChatHeaderPanels"), .package(name: "LockdownMode", path: "../LockdownMode"), .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "InputView", path: "../InputView"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"), .package(name: "TelegramXPC", path: "../TelegramXPC"),
    ] + macPackages + named,
    targets: recognition + recognitionScreen + models + screens
)
} else {
package = Package(name: "GalleryUI", dependencies: [.package(name: "Loom", path: "../Loom"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramRust", path: "../TelegramRust")], targets: recognition + [
    galleryRules,
    galleryRulesTests,
    .target(name: "FilePreviewRules", dependencies: [.product(name: "PlatformServices", package: "PlatformServices")]),
    .testTarget(name: "FilePreviewRulesTests", dependencies: ["FilePreviewRules", .product(name: "NamedPipeFixtures", package: "PlatformServices")]),
])
galleryRules.dependencies = [.product(name: "LoomGeometry", package: "Loom"), .product(name: "TelegramRust", package: "TelegramRust")]
galleryRules.exclude = [
    "FramePreviewSource.swift", "FramePreviews.swift",
    "VideoCaptions/VideoCaptionsReader.swift", "VideoCaptions/VideoCaptionsSession.swift",
]
galleryRulesTests.dependencies = ["GalleryRules"]
galleryRulesTests.exclude = [
    "FramePreviewSourceTests.swift",
    "VideoCaptions/VideoCaptionsReaderTests.swift", "VideoCaptions/VideoCaptionsSessionTests.swift",
]
}
