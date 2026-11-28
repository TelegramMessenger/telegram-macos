// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("HiddenChats", "../HiddenChats"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("GeneralRows", "../GeneralRows"),
    ("InputDataUI", "../InputDataUI"),
    ("AlertsUI", "../AlertsUI"),
    ("AvatarUI", "../AvatarUI"),
    ("LocalAnimations", "../LocalAnimations"),
    ("AppAnalytics", "../AppAnalytics"),
    ("LocationUI", "../LocationUI"),
    ("ChatUI", "../ChatUI"),
    ("InlineMediaGrid", "../InlineMediaGrid"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("InputTextView", "../InputTextView"),
    ("TGModernGrowingTextView", "../TGModernGrowingTextView"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("InlineStickers", "../InlineStickers"),
    ("SceneEffects", "../SceneEffects"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("EntertainmentUI", "../EntertainmentUI"),
    ("MediaRecorderUI", "../MediaRecorderUI"),
    ("FilePanels", "../FilePanels"),
    ("TelegramCallsCore", "../TelegramCallsCore"),
    ("StarsUI", "../StarsUI"),
    ("SelectPeersUI", "../SelectPeersUI"),
    ("PremiumStatusUI", "../PremiumStatusUI"),
    ("TelegramMediaPlayer", "../../submodules/telegram-ios/submodules/MediaPlayer"),
    ("MessageUtils", "../MessageUtils"),
    ("EmojiReplacements", "../EmojiReplacements"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("PerfLab", "../PerfLab"),
]

let package = Package(
    name: "StoriesUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "StoriesUI", targets: ["StoriesUI"]),
    ],
    dependencies: [
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "StoriesUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/StoriesUI",
            resources: [.process("Resources")]),
        .testTarget(
            name: "StoriesUITests",
            dependencies: [
                "StoriesUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "AvatarUI", package: "AvatarUI", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/StoriesUITests"),
    ]
)
