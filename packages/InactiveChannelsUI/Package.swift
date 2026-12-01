// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("AlertsUI", "../AlertsUI"),
    ("SharedCore", "../SharedCore"),
    ("HiddenChats", "../HiddenChats"),
    ("InputDataUI", "../InputDataUI"),
    ("GeneralRows", "../GeneralRows"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramUtils", "../TelegramUtils"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("PremiumUI", "../PremiumUI"),
    ("AppAnalytics", "../AppAnalytics"),
]

let package = Package(
    name: "InactiveChannelsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InactiveChannelsUI", targets: ["InactiveChannelsUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "InactiveChannelsUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/InactiveChannelsUI"),
    ]
)
