// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("HotKey", "../HotKey"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("InlineStickers", "../InlineStickers"),
    ("TelegramUtils", "../TelegramUtils"),
    ("LottiePlayer", "../LottiePlayer"),
    ("MessageMedia", "../MessageMedia"),
    ("SoundEffects", "../SoundEffects"),
    ("TelegramCallsCore", "../TelegramCallsCore"),
    ("CallVideoLayer", "../CallVideoLayer"),
    ("CallCaptions", "../CallCaptions"),
    ("InputDataUI", "../InputDataUI"),
    ("HiddenChatHooks", "../HiddenChatHooks"),
    ("BasicAlerts", "../BasicAlerts"),
    ("NoticeModals", "../NoticeModals"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("SelectPeersUI", "../SelectPeersUI"),
    ("TgVoipWebrtc", "../../submodules/tgcalls"),
    ("PushToTalk", "../PushToTalk"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
]

let package = Package(
    name: "GroupCallScreenUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "GroupCallScreenUI", targets: ["GroupCallScreenUI"]),
    ],
    dependencies: [
        .package(path: "../ChatModeTypes"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "GroupCallScreenUI",
            dependencies: [
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/GroupCallScreenUI",
            exclude: ["Loom"],
            swiftSettings: [.unsafeFlags(["-Xcc", "-DWEBRTC_MAC=1"])], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "GroupCallScreenUITests",
            dependencies: [
                "GroupCallScreenUI",
                .product(name: "CallCaptions", package: "CallCaptions"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramCallsCore", package: "TelegramCallsCore"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "rnoise", package: "rnoise"),
            ]),
    ]
)
