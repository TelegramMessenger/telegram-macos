// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("HiddenChats", "../HiddenChats"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("TelegramCallsCore", "../TelegramCallsCore"),
    ("PrivateCallScreen", "../PrivateCallScreen"),
    ("CallVideoLayer", "../CallVideoLayer"),
    ("AvatarUI", "../AvatarUI"),
    ("AlertsUI", "../AlertsUI"),
    ("SystemPermissions", "../SystemPermissions"),
    ("LocalAnimations", "../LocalAnimations"),
    ("GeneralRows", "../GeneralRows"),
    ("InputDataUI", "../InputDataUI"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("SelectPeersUI", "../SelectPeersUI"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("MessageUtils", "../MessageUtils"),
    ("DateSelectorUI", "../DateSelectorUI"),
    ("TgVoipWebrtc", "../../submodules/tgcalls"),
    ("PushToTalk", "../PushToTalk"),
    ("PerfLab", "../PerfLab"),
    ("SceneEffects", "../SceneEffects"),
]

let package = Package(
    name: "CallsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "CallsUI", targets: ["CallsUI"]),
    ],
    dependencies: [
        .package(name: "TelegramVoip", path: "../../submodules/telegram-ios/submodules/TelegramVoip"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "CallsUI",
            dependencies: [
                .product(name: "TelegramVoip", package: "TelegramVoip", condition: nil),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/CallsUI",
            swiftSettings: [.unsafeFlags(["-Xcc", "-DWEBRTC_MAC=1"])]),
    ]
)
