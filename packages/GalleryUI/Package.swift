// swift-tools-version:5.9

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
    ("InlineStickers", "../InlineStickers"),
    ("TelegramUtils", "../TelegramUtils"),
    ("AvatarUI", "../AvatarUI"),
    ("ShortPeerRow", "../ShortPeerRow"),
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
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "GalleryUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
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
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/GalleryUITests"),
    ]
)
