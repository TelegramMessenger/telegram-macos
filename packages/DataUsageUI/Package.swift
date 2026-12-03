// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("HiddenChats", "../HiddenChats"),
    ("InputDataUI", "../InputDataUI"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("AlertsUI", "../AlertsUI"),
    ("LocalAnimations", "../LocalAnimations"),
    ("AvatarUI", "../AvatarUI"),
    ("ProxyUtils", "../ProxyUtils"),
    ("FilePanels", "../FilePanels"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("AudioPlayerCore", "../AudioPlayerCore"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("InlineMediaGrid", "../InlineMediaGrid"),
    ("GraphCore", "../../submodules/telegram-ios/submodules/GraphCore"),
]

let package = Package(
    name: "DataUsageUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "DataUsageUI", targets: ["DataUsageUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "DataUsageUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/DataUsageUI",
            exclude: ["Loom"], resources: [.process("Resources/StorageUsageAssets.xcassets")], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "DataUsageUITests",
            dependencies: [
                "DataUsageUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
            ]),
    ]
)
