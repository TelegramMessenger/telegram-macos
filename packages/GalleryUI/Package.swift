// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("DocumentXPC", "../DocumentXPC"),
    ("SecureIdUtils", "../SecureIdUtils"),
    ("SharedCore", "../SharedCore"),
    ("HiddenChats", "../HiddenChats"),
    ("LockdownMode", "../LockdownMode"),
    ("InstantPageUI", "../InstantPageUI"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("GeneralRows", "../GeneralRows"),
    ("AvatarUI", "../AvatarUI"),
    ("AlertsUI", "../AlertsUI"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("AudioPlayerCore", "../AudioPlayerCore"),
    ("LocalAnimations", "../LocalAnimations"),
    ("MessageUtils", "../MessageUtils"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("InAppVideoServices", "../InAppVideoServices"),
    ("TextRecognizing", "../TextRecognizing"),
    ("ExternalVideoUtils", "../ExternalVideoUtils"),
    ("Translate", "../Translate"),
    ("InputTextView", "../InputTextView"),
    ("CaptureExclusion", "../CaptureExclusion"),
    ("FilePanels", "../FilePanels"),
    ("TelegramMediaPlayer", "../../submodules/telegram-ios/submodules/MediaPlayer"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("InputDataUI", "../InputDataUI"),
    ("PerfLab", "../PerfLab"),
    ("AppAnalytics", "../AppAnalytics"),
]

let package = Package(
    name: "GalleryUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "GalleryUI", targets: ["GalleryUI"]),
    ],
    dependencies: [
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "GalleryUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/GalleryUI"),
        .testTarget(
            name: "GalleryUITests",
            dependencies: [
                "GalleryUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/GalleryUITests"),
    ]
)
