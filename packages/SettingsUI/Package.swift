// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("AlertsUI", "../AlertsUI"),
    ("AvatarEditorUI", "../AvatarEditorUI"),
    ("AvatarUI", "../AvatarUI"),
    ("SharedCore", "../SharedCore"),
    ("HiddenChats", "../HiddenChats"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("EDSunriseSet", "../EDSunriseSet"),
    ("FilePanels", "../FilePanels"),
    ("GeneralRows", "../GeneralRows"),
    ("InputDataUI", "../InputDataUI"),
    ("LockdownMode", "../LockdownMode"),
    ("LocalAgent", "../LocalAgent"),
    ("LocalAnimations", "../LocalAnimations"),
    ("PhoneNumberUtils", "../PhoneNumberUtils"),
    ("PremiumStatusUI", "../PremiumStatusUI"),
    ("ProxyUtils", "../ProxyUtils"),
    ("Reactions", "../Reactions"),
    ("SceneEffects", "../SceneEffects"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("SelectPeersUI", "../SelectPeersUI"),
    ("TGModernGrowingTextView", "../TGModernGrowingTextView"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramLinks", "../TelegramLinks"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramUtils", "../TelegramUtils"),
    ("WallpaperUI", "../WallpaperUI"),
    ("SystemPermissions", "../SystemPermissions"),
    ("Translate", "../Translate"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
]

let package = Package(
    name: "SettingsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "SettingsUI", targets: ["SettingsUI"]),
        .library(name: "AccountResetSupport", targets: ["AccountResetSupport"]),
    ],
    dependencies: [
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "SettingsUI",
            dependencies: [
                "AccountResetSupport",
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/SettingsUI"),
        .target(
            name: "AccountResetSupport",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/AccountResetSupport"),
        .testTarget(
            name: "SettingsUIAccountResetTests",
            dependencies: [
                "SettingsUI",
                "AccountResetSupport",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "rnoise", package: "rnoise"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "GeneralRows", package: "GeneralRows"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
            ],
            path: "Tests/SettingsUIAccountResetTests"),
    ]
)
