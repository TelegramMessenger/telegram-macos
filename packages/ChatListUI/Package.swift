// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("PerfLab", "../PerfLab"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("FocusFilterCore", "../FocusFilterCore"),
    ("HiddenChats", "../HiddenChats"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("FetchManager", "../FetchManager"),
    ("Reactions", "../Reactions"),
    ("LocalAnimations", "../LocalAnimations"),
    ("GeneralRows", "../GeneralRows"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("InputDataUI", "../InputDataUI"),
    ("AlertsUI", "../AlertsUI"),
    ("AvatarUI", "../AvatarUI"),
    ("InlineMediaGrid", "../InlineMediaGrid"),
    ("GalleryUI", "../GalleryUI"),
    ("MessageUtils", "../MessageUtils"),
    ("MessageTextUtils", "../MessageTextUtils"),
    ("SceneEffects", "../SceneEffects"),
    ("PremiumStatusUI", "../PremiumStatusUI"),
    ("StarsUI", "../StarsUI"),
    ("PasskeysUI", "../PasskeysUI"),
    ("ProxyUtils", "../ProxyUtils"),
    ("CommunityUI", "../CommunityUI"),
    ("SelectPeersUI", "../SelectPeersUI"),
    ("FolderSharingUI", "../FolderSharingUI"),
    ("WebAppUI", "../WebAppUI"),
    ("StoriesUI", "../StoriesUI"),
    ("PeerMediaUI", "../PeerMediaUI"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatUI", "../ChatUI"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("HTMLBubbles", "../HTMLBubbles"),
    ("AppAnalytics", "../AppAnalytics"),
    ("RevealOptions", "../RevealOptions"),
]

let package = Package(
    name: "ChatListUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatListUI", targets: ["ChatListUI"]),
    ],
    dependencies: [
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) } + [
        .package(name: "TLottie", path: "../TLottie"),
    ],
    targets: [
        .target(
            name: "ChatListUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/ChatListUI"),
        .testTarget(
            name: "ChatListUITests",
            dependencies: [
                "ChatListUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramMedia", package: "TelegramMedia", condition: nil),
                .product(name: "TLottie", package: "TLottie", condition: nil),
                .product(name: "LocalAnimations", package: "LocalAnimations", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "GeneralRows", package: "GeneralRows", condition: nil),
                .product(name: "MessageTextUtils", package: "MessageTextUtils", condition: nil),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/ChatListUITests"),
    ]
)
