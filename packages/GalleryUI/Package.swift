// swift-tools-version:5.9

import PackageDescription

let recognition: [Target] = [
    .target(name: "GalleryRecognitionModel"),
    .testTarget(name: "GalleryRecognitionModelTests", dependencies: ["GalleryRecognitionModel"]),
]
let recognitionLibraries = ["InputDataUI", "OnDeviceSpeech", "PlatformServices", "SharedCore", "TelegramTheme"].map { Target.Dependency.product(name: $0, package: $0) }
    + ["LoomCore", "LoomUI"].map { .product(name: $0, package: "Loom") }
let recognitionScreen: [Target] = [
    .target(name: "GalleryRecognition", dependencies: ["GalleryRecognitionModel"] + recognitionLibraries,
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    .testTarget(name: "GalleryRecognitionTests", dependencies: ["GalleryRecognition", .product(name: "DocumentXPC", package: "DocumentXPC")] + recognitionLibraries),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""

let galleryRules: Target = .target(
    name: "GalleryRules",
    dependencies: [
        .product(name: "HLSPlayback", package: "HLSPlayback"),
        .product(name: "LoomUI", package: "Loom"),
        .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "SharedCore", package: "SharedCore"),
    ])
let galleryRulesTests: Target = .testTarget(
    name: "GalleryRulesTests",
    dependencies: ["GalleryRules", .product(name: "HLSPlayback", package: "HLSPlayback"), .product(name: "SharedCore", package: "SharedCore")])

let playerLibraries = ["HLSPlayback", "LottiePlayer", "MediaPlayerCore", "SharedCore", "TelegramMedia", "TelegramMediaImages"]
let galleryPlayer: Target = .target(
    name: "GalleryPlayer",
    dependencies: [.product(name: "LoomUI", package: "Loom")] + playerLibraries.map { .product(name: $0, package: $0) })
let galleryPlayerTests: Target = .testTarget(
    name: "GalleryPlayerTests",
    dependencies: ["GalleryPlayer"] + ["HLSPlayback", "LottiePlayer", "MediaPlayerCore", "SharedCore", "TelegramMedia"].map { .product(name: $0, package: $0) }
        + (portableOnly ? [] : [.product(name: "PlatformMac", package: "PlatformMac", condition: .when(platforms: [.macOS]))]))

let package: Package
if !portableOnly {
let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("PlatformMac", "../PlatformMac"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramMedia", "../TelegramMedia"),
    ("MediaPlayerCore", "../MediaPlayerCore"),
    ("LottiePlayer", "../LottiePlayer"),
    ("HLSPlayback", "../HLSPlayback"),
    ("MediaDecodeXPC", "../MediaDecodeXPC"),
    ("LocalAnimations", "../LocalAnimations"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("InputTextView", "../InputTextView"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("AppAnalytics", "../AppAnalytics"),
]

package = Package(
    name: "GalleryUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "GalleryUI", targets: ["GalleryUI"]),
    ],
    dependencies: [
        .package(name: "LockdownMode", path: "../LockdownMode"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "DocumentXPC", path: "../DocumentXPC"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "InputView", path: "../InputView"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: recognition + recognitionScreen + [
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
                .product(name: "LockdownDialogs", package: "LockdownMode"),
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomGeometry", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "PlatformServices", package: "PlatformServices"),
                "FilePreviewRules",
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/GalleryUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "GalleryUITests",
            dependencies: [
                "GalleryPlayer",
                "GalleryUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "MediaPlayerCore", package: "MediaPlayerCore"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"), .product(name: "LoomAppKit", package: "LoomAppKit"),
                .product(name: "LoomGeometry", package: "Loom"),
            ],
            path: "Tests/GalleryUITests"),
        .target(name: "FilePreviewRules"),
        .testTarget(name: "FilePreviewRulesTests", dependencies: ["FilePreviewRules"]),
    ]
)
} else {
package = Package(name: "GalleryUI", targets: recognition + [
    galleryRules,
    galleryRulesTests,
    .target(name: "FilePreviewRules"),
    .testTarget(name: "FilePreviewRulesTests", dependencies: ["FilePreviewRules"]),
])
if engine.isEmpty {
    galleryRules.dependencies = []
    galleryRules.exclude = [
        "FramePreviewSource.swift", "FramePreviews.swift", "GalleryPhotoCaption.swift", "GallerySaveNotice.swift",
        "VideoCaptions/VideoCaptionsReader.swift", "VideoCaptions/VideoCaptionsSession.swift",
    ]
    galleryRulesTests.dependencies = ["GalleryRules"]
    galleryRulesTests.exclude = [
        "FramePreviewSourceTests.swift", "GalleryPhotoCaptionTests.swift", "GallerySaveNoticeTests.swift",
        "VideoCaptions/VideoCaptionsReaderTests.swift", "VideoCaptions/VideoCaptionsSessionTests.swift",
    ]
} else {
    package.products = ["GalleryPlayer", "GalleryRules"].map { .library(name: $0, targets: [$0]) }
    package.dependencies = (["Loom", "PlatformServices"] + playerLibraries).map { .package(name: $0, path: "../" + $0) }
    package.targets += [galleryPlayer, galleryPlayerTests]
}
}
if portableOnly && !engine.isEmpty {
    package.dependencies += ["DocumentXPC", "InputDataUI", "LoomTelegram", "OnDeviceSpeech", "TelegramTheme"].map { .package(name: $0, path: "../" + $0) }
    package.targets += recognitionScreen
}
