// swift-tools-version:5.9

import PackageDescription

let recognition: [Target] = [
    .target(name: "GalleryRecognitionModel"),
    .testTarget(name: "GalleryRecognitionModelTests", dependencies: ["GalleryRecognitionModel"]),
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

let package: Package
if !portableOnly {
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
    ("LocalAnimations", "../LocalAnimations"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("InputTextView", "../InputTextView"),
    ("TelegramMediaPlayer", "../../submodules/telegram-ios/submodules/MediaPlayer"),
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
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "InputView", path: "../InputView"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: recognition + [
        galleryRules,
        galleryRulesTests,
        .target(
            name: "GalleryUI",
            dependencies: [
                "GalleryRules",
                "GalleryRecognitionModel",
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
package = Package(name: "GalleryUI", dependencies: [
    .package(name: "HLSPlayback", path: "../HLSPlayback"), .package(name: "RangeSet", path: "../../submodules/telegram-ios/submodules/Utils/RangeSet"),
], targets: recognition + [
    galleryRules,
    galleryRulesTests,
    .target(name: "GalleryUI", dependencies: ["HLSPlayback", "RangeSet"], path: "Sources/GalleryUI", exclude: ["Loom"],
            sources: ["HLSNative/HLSBufferingStatus.swift", "HLSNative/HLSNativePartFile.swift"]),
    .testTarget(name: "GalleryUITests", dependencies: ["GalleryUI"], path: "Tests/GalleryUITests", sources: ["HLSNativePartFileTests.swift"]),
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
    package.products = [.library(name: "GalleryRules", targets: ["GalleryRules"])]
    package.dependencies = ["HLSPlayback", "Loom", "PlatformServices", "SharedCore"].map { .package(name: $0, path: "../" + $0) }
        + [.package(name: "TelegramEngine", path: engine)]
    package.targets.first { $0.name == "GalleryUI" }?.dependencies = ["HLSPlayback", .product(name: "RangeSet", package: "TelegramEngine")]
}
}
