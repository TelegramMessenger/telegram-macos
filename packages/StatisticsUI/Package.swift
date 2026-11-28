// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("GeneralRows", "../GeneralRows"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("AvatarUI", "../AvatarUI"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("LocalAnimations", "../LocalAnimations"),
    ("GraphUI", "../GraphUI"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("MessageTextUtils", "../MessageTextUtils"),
    ("BoostUI", "../BoostUI"),
    ("InviteLinksUI", "../InviteLinksUI"),
    ("GraphCore", "../../submodules/telegram-ios/submodules/GraphCore"),
    ("AppAnalytics", "../AppAnalytics"),
]

let package = Package(
    name: "StatisticsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "StatisticsUI", targets: ["StatisticsUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "StatisticsUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/StatisticsUI"),
    ]
)
