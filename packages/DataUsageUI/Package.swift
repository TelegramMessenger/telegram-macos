// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("HiddenChats", "../HiddenChats"),
    ("InputDataUI", "../InputDataUI"),
    ("GeneralRows", "../GeneralRows"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("AlertsUI", "../AlertsUI"),
    ("LocalAnimations", "../LocalAnimations"),
    ("AvatarUI", "../AvatarUI"),
    ("ProxyUtils", "../ProxyUtils"),
    ("FilePanels", "../FilePanels"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("SystemPermissions", "../SystemPermissions"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("AudioPlayerCore", "../AudioPlayerCore"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("InlineMediaGrid", "../InlineMediaGrid"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("GraphCore", "../../submodules/telegram-ios/submodules/GraphCore"),
]

let package = Package(
    name: "DataUsageUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "DataUsageUI", targets: ["DataUsageUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "DataUsageUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/DataUsageUI",
            resources: [.process("Resources/StorageUsageAssets.xcassets")]),
    ]
)
